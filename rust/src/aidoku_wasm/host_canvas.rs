//! `canvas` WASM host imports (basic raster compositing used by some sources
//! for page image deobfuscation). `fill`/`stroke`/`draw_text`/font loading are
//! stubbed (return success/no-op) same as the Dart engine -- real Aidoku
//! sources overwhelmingly only use `draw_image`/`copy_image`/`get_image`.
//!
//! The signatures follow aidoku-rs (`crates/lib/src/imports/canvas.rs`):
//! coordinates and sizes are `f32`. The engine checks every import's type
//! when a source is instantiated, so a source importing a function whose
//! signature differs here cannot be loaded at all, stubs included.

use image::{imageops, GenericImageView, ImageEncoder, RgbaImage};
use wasmi::{Caller, Linker};

use super::store::{GlobalStore, StoredValue};
use super::HostState;

pub(crate) fn link(linker: &mut Linker<HostState>) -> anyhow::Result<()> {
    linker.func_wrap(
        "canvas",
        "new_context",
        |mut caller: Caller<'_, HostState>, width: f32, height: f32| -> i32 {
            if width <= 0.0 || height <= 0.0 {
                return -6;
            }
            let img = RgbaImage::new(width as u32, height as u32);
            caller
                .data_mut()
                .store
                .store(StoredValue::CanvasContext(img))
        },
    )?;

    linker.func_wrap(
        "canvas",
        "set_transform",
        |_: Caller<'_, HostState>,
         _context: i32,
         _translate_x: f32,
         _translate_y: f32,
         _scale_x: f32,
         _scale_y: f32,
         _rotate_angle: f32|
         -> i32 { 0 },
    )?;

    linker.func_wrap(
        "canvas",
        "draw_image",
        |mut caller: Caller<'_, HostState>,
         ctx: i32,
         img: i32,
         dst_x: f32,
         dst_y: f32,
         dst_w: f32,
         dst_h: f32|
         -> i32 { draw_or_copy(&mut caller, ctx, img, None, (dst_x, dst_y, dst_w, dst_h)) },
    )?;

    linker.func_wrap(
        "canvas",
        "copy_image",
        |mut caller: Caller<'_, HostState>,
         ctx: i32,
         img: i32,
         src_x: f32,
         src_y: f32,
         src_w: f32,
         src_h: f32,
         dst_x: f32,
         dst_y: f32,
         dst_w: f32,
         dst_h: f32|
         -> i32 {
            draw_or_copy(
                &mut caller,
                ctx,
                img,
                Some((src_x, src_y, src_w, src_h)),
                (dst_x, dst_y, dst_w, dst_h),
            )
        },
    )?;

    linker.func_wrap(
        "canvas",
        "fill",
        |_: Caller<'_, HostState>,
         _context: i32,
         _path: i32,
         _r: f32,
         _g: f32,
         _b: f32,
         _a: f32|
         -> i32 { 0 },
    )?;
    linker.func_wrap(
        "canvas",
        "stroke",
        |_: Caller<'_, HostState>, _context: i32, _path: i32, _style: i32| -> i32 { 0 },
    )?;
    linker.func_wrap(
        "canvas",
        "draw_text",
        |_: Caller<'_, HostState>,
         _context: i32,
         _text_ptr: i32,
         _text_len: i32,
         _size: f32,
         _x: f32,
         _y: f32,
         _font: i32,
         _r: f32,
         _g: f32,
         _b: f32,
         _a: f32|
         -> i32 { 0 },
    )?;
    linker.func_wrap(
        "canvas",
        "new_font",
        |_: Caller<'_, HostState>, _a: i32, _b: i32| -> i32 { 1 },
    )?;
    linker.func_wrap(
        "canvas",
        "system_font",
        |_: Caller<'_, HostState>, _weight: i32| -> i32 { 1 },
    )?;
    linker.func_wrap(
        "canvas",
        "load_font",
        |_: Caller<'_, HostState>, _a: i32, _b: i32| -> i32 { 1 },
    )?;

    linker.func_wrap(
        "canvas",
        "get_image",
        |mut caller: Caller<'_, HostState>, ctx: i32| -> i32 {
            let png = match caller.data().store.get(ctx) {
                Some(StoredValue::CanvasContext(img)) => encode_png(img),
                _ => return -1,
            };
            match png {
                Some(bytes) => caller.data_mut().store.store(StoredValue::Bytes(bytes)),
                None => -1,
            }
        },
    )?;

    linker.func_wrap(
        "canvas",
        "new_image",
        |mut caller: Caller<'_, HostState>, data_ptr: i32, data_len: i32| -> i32 {
            let mem = caller.data().memory.unwrap();
            let bytes = match super::memory::read_bytes(mem, &caller, data_ptr, data_len) {
                Ok(b) => b,
                Err(_) => return -3,
            };
            match image::load_from_memory(&bytes) {
                Ok(decoded) => caller
                    .data_mut()
                    .store
                    .store(StoredValue::Image(decoded.to_rgba8())),
                Err(_) => -3,
            }
        },
    )?;

    linker.func_wrap(
        "canvas",
        "get_image_data",
        |mut caller: Caller<'_, HostState>, img: i32| -> i32 {
            let png = match decoded_image(&mut caller.data_mut().store, img) {
                Some(image) => encode_png(image),
                None => return -3,
            };
            match png {
                Some(bytes) => caller.data_mut().store.store(StoredValue::Bytes(bytes)),
                None => -3,
            }
        },
    )?;

    linker.func_wrap(
        "canvas",
        "get_image_width",
        |mut caller: Caller<'_, HostState>, img: i32| -> f32 {
            decoded_image(&mut caller.data_mut().store, img)
                .map(|i| i.width() as f32)
                .unwrap_or(-3.0)
        },
    )?;

    linker.func_wrap(
        "canvas",
        "get_image_height",
        |mut caller: Caller<'_, HostState>, img: i32| -> f32 {
            decoded_image(&mut caller.data_mut().store, img)
                .map(|i| i.height() as f32)
                .unwrap_or(-3.0)
        },
    )?;

    Ok(())
}

pub(crate) fn encode_png(img: &RgbaImage) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    image::codecs::png::PngEncoder::new(&mut out)
        .write_image(
            img,
            img.width(),
            img.height(),
            image::ExtendedColorType::Rgba8,
        )
        .ok()?;
    Some(out)
}

/// Decodes a `Bytes` descriptor into an `Image` in place (once) and lends
/// it out: callers borrow the decoded pixels, as a descrambler copying many
/// tiles out of one page would otherwise clone the whole page per tile.
fn decoded_image(store: &mut GlobalStore, desc: i32) -> Option<&RgbaImage> {
    if let Some(StoredValue::Bytes(bytes)) = store.get(desc) {
        let decoded = image::load_from_memory(bytes).ok()?.to_rgba8();
        store.set(desc, StoredValue::Image(decoded));
    }
    match store.get(desc) {
        Some(StoredValue::Image(img)) => Some(img),
        _ => None,
    }
}

fn draw_or_copy(
    caller: &mut Caller<'_, HostState>,
    ctx: i32,
    img_desc: i32,
    src_rect: Option<(f32, f32, f32, f32)>,
    dst: (f32, f32, f32, f32),
) -> i32 {
    let store = &mut caller.data_mut().store;
    if decoded_image(store, img_desc).is_none() {
        return -3;
    }
    // The context is taken out while drawing so the source can stay borrowed
    // from the store (a source image is never a context, so they differ).
    let mut target = match store.get_mut(ctx) {
        Some(StoredValue::CanvasContext(target)) => std::mem::take(target),
        _ => return -1,
    };
    if let Some(StoredValue::Image(src)) = store.get(img_desc) {
        composite(&mut target, src, src_rect, dst);
    }
    store.set(ctx, StoredValue::CanvasContext(target));
    0
}

/// Draws `src` (or its `src_rect` part) into the `dst` rectangle of
/// `target`, scaling it to fit. Like a canvas, whatever falls outside the
/// target is clipped rather than dropping the whole tile, and a negative
/// offset shifts the tile left or up.
fn composite(
    target: &mut RgbaImage,
    src: &RgbaImage,
    src_rect: Option<(f32, f32, f32, f32)>,
    dst: (f32, f32, f32, f32),
) {
    let (sx, sy, sw, sh) = match src_rect {
        Some((sx, sy, sw, sh)) => {
            let sx = sx.max(0.0) as u32;
            let sy = sy.max(0.0) as u32;
            let sw = (sw as u32).min(src.width().saturating_sub(sx)).max(1);
            let sh = (sh as u32).min(src.height().saturating_sub(sy)).max(1);
            (sx, sy, sw, sh)
        }
        None => (0, 0, src.width(), src.height()),
    };
    let cropped = imageops::crop_imm(src, sx, sy, sw, sh);

    // Both edges are rounded, not the origin and the size apart, so tiles
    // laid out at fractional positions meet without a 1px seam or overlap.
    let (dst_x, dst_y, dst_w, dst_h) = dst;
    let left = dst_x.round() as i64;
    let top = dst_y.round() as i64;
    let width = ((dst_x + dst_w).round() as i64 - left).max(1) as u32;
    let height = ((dst_y + dst_h).round() as i64 - top).max(1) as u32;

    if width != cropped.width() || height != cropped.height() {
        let resized = imageops::resize(&*cropped, width, height, imageops::FilterType::Lanczos3);
        imageops::replace(target, &resized, left, top);
    } else {
        imageops::replace(target, &*cropped, left, top);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    const RED: Rgba<u8> = Rgba([255, 0, 0, 255]);

    fn red(width: u32, height: u32) -> RgbaImage {
        RgbaImage::from_pixel(width, height, RED)
    }

    #[test]
    fn a_tile_past_the_edge_is_clipped_not_dropped() {
        let mut canvas = RgbaImage::new(10, 10);
        composite(&mut canvas, &red(4, 4), None, (8.0, 8.0, 4.0, 4.0));
        assert_eq!(*canvas.get_pixel(9, 9), RED);
        assert_eq!(canvas.get_pixel(7, 7).0[3], 0);
    }

    #[test]
    fn a_negative_offset_shifts_the_tile() {
        let mut canvas = RgbaImage::new(10, 10);
        composite(&mut canvas, &red(4, 4), None, (-2.0, -2.0, 4.0, 4.0));
        assert_eq!(*canvas.get_pixel(0, 0), RED);
        assert_eq!(*canvas.get_pixel(1, 1), RED);
        assert_eq!(canvas.get_pixel(2, 2).0[3], 0);
    }

    #[test]
    fn copies_a_part_of_the_source() {
        let mut src = RgbaImage::new(4, 4);
        src.put_pixel(2, 2, RED);
        let mut canvas = RgbaImage::new(4, 4);
        composite(
            &mut canvas,
            &src,
            Some((2.0, 2.0, 1.0, 1.0)),
            (0.0, 0.0, 1.0, 1.0),
        );
        assert_eq!(*canvas.get_pixel(0, 0), RED);
    }

    #[test]
    fn fractional_tiles_leave_no_seam() {
        // A 10px page in three columns of 10/3 px each.
        let mut canvas = RgbaImage::new(10, 1);
        let w = 10.0 / 3.0;
        for i in 0..3 {
            composite(
                &mut canvas,
                &red(4, 1),
                Some((0.0, 0.0, 4.0, 1.0)),
                (i as f32 * w, 0.0, w, 1.0),
            );
        }
        for x in 0..10 {
            assert_eq!(*canvas.get_pixel(x, 0), RED, "pixel {x}");
        }
    }

    #[test]
    fn decodes_stored_bytes_once() {
        let mut store = GlobalStore::new();
        let desc = store.store(StoredValue::Bytes(encode_png(&red(3, 2)).unwrap()));
        assert_eq!(
            decoded_image(&mut store, desc).map(|i| i.dimensions()),
            Some((3, 2))
        );
        assert!(matches!(store.get(desc), Some(StoredValue::Image(_))));
        assert_eq!(
            decoded_image(&mut store, desc).map(|i| i.dimensions()),
            Some((3, 2))
        );
    }
}
