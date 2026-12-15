import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/subsampling_image_resolver.dart';

import '../../library/local_scan_fixture.dart' show png;

void main() {
  test('pixels become a top-down 32-bit BMP, each pixel BGRA with an alpha '
      'mask', () {
    // Two pixels: opaque red, then half-transparent blue.
    final rgba = Uint8List.fromList([255, 0, 0, 255, 0, 0, 255, 128]);
    final bmp = encodeBmp32(rgba, 2, 1);
    final header = ByteData.sublistView(bmp);

    expect(String.fromCharCodes(bmp.sublist(0, 2)), 'BM');
    expect(header.getUint32(2, Endian.little), bmp.length);
    // A V4 header: the alpha mask tells the native reader the fourth byte
    // is alpha, not reserved.
    expect(header.getUint32(10, Endian.little), 14 + 108);
    expect(header.getUint32(14, Endian.little), 108);
    expect(header.getInt32(18, Endian.little), 2);
    expect(header.getInt32(22, Endian.little), -1);
    expect(header.getUint16(28, Endian.little), 32);
    expect(header.getUint32(30, Endian.little), 3); // BI_BITFIELDS
    expect(header.getUint32(66, Endian.little), 0xFF000000);
    expect(bmp.sublist(14 + 108), [0, 0, 255, 255, 255, 0, 0, 128]);
  });

  testWidgets('an image Flutter decoded becomes a BMP the native decoder '
      'reads with no system codec (#1151)', (tester) async {
    await tester.runAsync(() async {
      final bmp = await decodeWithFlutterToBmp(png);
      final header = ByteData.sublistView(bmp);
      expect(String.fromCharCodes(bmp.sublist(0, 2)), 'BM');
      expect(header.getInt32(18, Endian.little), 16);
      expect(header.getInt32(22, Endian.little), -16);
      expect(header.getUint16(28, Endian.little), 32);
      expect(bmp.length, 14 + 108 + 16 * 16 * 4);
    });
  });

  test('nothing is converted to BMP off Android', () async {
    expect(
      await convertAndroidImageToBmp('/nonexistent/mangayomi/page.jpg'),
      isNull,
    );
  });
}
