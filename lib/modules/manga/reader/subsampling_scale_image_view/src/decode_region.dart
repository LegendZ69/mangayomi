import 'dart:ui';

/// The region of the file a view decodes, in the image as the decoder
/// reports it ([imageWidth] x [imageHeight], borders cropped or not): the
/// whole image, or the part of [srcRect] (a half of a split wide page, a
/// slice of a tall one) that lies in it. Null when none of it does.
///
/// [srcRect] was cut from the size the page reported when it loaded, and
/// toggling Crop borders since changes that size. The native decoders copy
/// rows without bounds checks, so a region past the image's edge read
/// outside its pixels.
Rect? decodeRegion({
  required Rect? srcRect,
  required int imageWidth,
  required int imageHeight,
}) {
  final image = Rect.fromLTWH(
    0,
    0,
    imageWidth.toDouble(),
    imageHeight.toDouble(),
  );
  if (srcRect == null) return image;
  // Whole pixels: a half of an odd width starts or ends on .5.
  final region = Rect.fromLTRB(
    srcRect.left.roundToDouble(),
    srcRect.top.roundToDouble(),
    srcRect.right.roundToDouble(),
    srcRect.bottom.roundToDouble(),
  ).intersect(image);
  if (region.width <= 0 || region.height <= 0) return null;
  return region;
}
