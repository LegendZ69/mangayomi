import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/subsampling_image_resolver.dart';

// The page decoder of lib/ffi/image_decoder.cpp, which flutter test builds
// through hook/build.dart. Its BMP reader is the same on every platform.
const _asset = 'package:mangayomi/subsampling_scale_image_view.dart';

@Native<
  Pointer<Void> Function(Pointer<Utf8>, Bool, Pointer<Int32>, Pointer<Int32>)
>(symbol: 'init_decoder', assetId: _asset)
external Pointer<Void> _initDecoder(
  Pointer<Utf8> path,
  bool cropBorders,
  Pointer<Int32> width,
  Pointer<Int32> height,
);

@Native<
  Bool Function(
    Pointer<Void>,
    Int32,
    Int32,
    Int32,
    Int32,
    Int32,
    Pointer<Uint8>,
  )
>(symbol: 'decode_region', assetId: _asset)
external bool _decodeRegion(
  Pointer<Void> ctx,
  int left,
  int top,
  int right,
  int bottom,
  int sampleSize,
  Pointer<Uint8> out,
);

@Native<Void Function(Pointer<Void>)>(symbol: 'free_decoder', assetId: _asset)
external void _freeDecoder(Pointer<Void> ctx);

/// The size the decoder reports for [file], or null when it rejects it.
List<int>? _size(File file, {bool cropBorders = false}) {
  final path = file.path.toNativeUtf8();
  final w = calloc<Int32>();
  final h = calloc<Int32>();
  try {
    final ctx = _initDecoder(path, cropBorders, w, h);
    if (ctx.address == 0) return null;
    _freeDecoder(ctx);
    return [w.value, h.value];
  } finally {
    calloc.free(path);
    calloc.free(w);
    calloc.free(h);
  }
}

/// Every pixel of [file], as the RGBA the reader hands Flutter.
List<int> _pixels(File file) {
  final path = file.path.toNativeUtf8();
  final w = calloc<Int32>();
  final h = calloc<Int32>();
  try {
    final ctx = _initDecoder(path, false, w, h);
    expect(ctx.address, isNot(0), reason: 'the decoder rejected the file');
    final length = w.value * h.value * 4;
    final out = calloc<Uint8>(length);
    try {
      expect(_decodeRegion(ctx, 0, 0, w.value, h.value, 1, out), isTrue);
      return List.of(out.asTypedList(length));
    } finally {
      calloc.free(out);
      _freeDecoder(ctx);
    }
  } finally {
    calloc.free(path);
    calloc.free(w);
    calloc.free(h);
  }
}

/// A 32-bit BMP with a 40-byte info header, rows top down.
Uint8List _bmp({
  required int width,
  required int height,
  required List<int> bgra,
  int compression = 0,
  int? fileLength,
}) {
  const offset = 54;
  final out = Uint8List(fileLength ?? offset + bgra.length);
  ByteData.sublistView(out)
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x4D)
    ..setUint32(2, out.length, Endian.little)
    ..setUint32(10, offset, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, width, Endian.little)
    ..setInt32(22, -height, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 32, Endian.little)
    ..setUint32(30, compression, Endian.little);
  final end = (offset + bgra.length).clamp(0, out.length);
  out.setRange(offset, end, bgra);
  return out;
}

void main() {
  late Directory dir;
  late int n;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('native_bmp');
    n = 0;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  File write(List<int> bytes) =>
      File('${dir.path}/${n++}.bmp')..writeAsBytesSync(bytes);

  test('a BMP whose width overflows its row size is rejected rather than '
      'read past the row buffer', () {
    // 0x40000010 * 4 wraps to 64 in an int: a 64-byte row buffer, and reads
    // of the reported width far past it.
    final crafted = _bmp(
      width: 0x40000010,
      height: 16,
      bgra: const [],
      fileLength: 1100,
    );
    expect(_size(write(crafted), cropBorders: true), isNull);
    expect(_size(write(crafted)), isNull);
  });

  test('a BMP with no width, or a negative one, is rejected', () {
    expect(_size(write(_bmp(width: 0, height: 4, bgra: const [1]))), isNull);
    expect(_size(write(_bmp(width: -4, height: 4, bgra: const [1]))), isNull);
    expect(_size(write(_bmp(width: 2, height: 2, bgra: List.filled(16, 9)))), [
      2,
      2,
    ]);
  });

  test('a region one pixel past the edge, as the right half of an odd width '
      'rounds to, repeats the edge rather than failing or reading past it', () {
    final file = write(
      _bmp(
        width: 3,
        height: 1,
        bgra: const [1, 2, 3, 0, 4, 5, 6, 0, 7, 8, 9, 0],
      ),
    );
    final path = file.path.toNativeUtf8();
    final w = calloc<Int32>();
    final h = calloc<Int32>();
    final out = calloc<Uint8>(2 * 4);
    try {
      final ctx = _initDecoder(path, false, w, h);
      expect(ctx.address, isNot(0));
      try {
        // Width 3 split at 1.5: the right half rounds to 2..4.
        expect(_decodeRegion(ctx, 2, 0, 4, 1, 1, out), isTrue);
        expect(out.asTypedList(8), [9, 8, 7, 255, 9, 8, 7, 255]);
        // Nothing of the image in it.
        expect(_decodeRegion(ctx, 3, 0, 5, 1, 1, out), isFalse);
        expect(_decodeRegion(ctx, -1, 0, 1, 1, 1, out), isFalse);
      } finally {
        _freeDecoder(ctx);
      }
    } finally {
      calloc.free(path);
      calloc.free(w);
      calloc.free(h);
      calloc.free(out);
    }
  });

  test('a BI_RGB BMP is opaque: its fourth byte is reserved, often 0', () {
    final file = write(
      _bmp(width: 2, height: 1, bgra: const [10, 20, 30, 0, 40, 50, 60, 7]),
    );
    expect(_pixels(file), [30, 20, 10, 255, 60, 50, 40, 255]);
  });

  test('a BMP with an alpha mask comes out premultiplied, as Flutter takes '
      'rgba8888', () {
    final bmp = encodeBmp32(
      Uint8List.fromList([255, 255, 255, 0, 255, 0, 0, 128, 0, 0, 255, 255]),
      3,
      1,
    );
    expect(_pixels(write(bmp)), [0, 0, 0, 0, 128, 0, 0, 128, 0, 0, 255, 255]);
  });

  testWidgets('a page Flutter decoded is a BMP the native decoder reads '
      'wherever the system decoder cannot (Android 7 to 10)', (tester) async {
    await tester.runAsync(() async {
      // A 2 by 2 PNG: red, green on top, blue, white below.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const colours = [
        Color(0xFFFF0000),
        Color(0xFF00FF00),
        Color(0xFF0000FF),
        Color(0xFFFFFFFF),
      ];
      for (var i = 0; i < 4; i++) {
        canvas.drawRect(
          Rect.fromLTWH((i % 2).toDouble(), (i ~/ 2).toDouble(), 1, 1),
          Paint()..color = colours[i],
        );
      }
      final image = await recorder.endRecording().toImage(2, 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();

      final bmp = await decodeWithFlutterToBmp(png!.buffer.asUint8List());
      final file = write(bmp);
      expect(_size(file), [2, 2]);
      expect(_pixels(file), [
        255, 0, 0, 255, 0, 255, 0, 255, //
        0, 0, 255, 255, 255, 255, 255, 255,
      ]);
    });
  });
}
