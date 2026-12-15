import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/decode_region.dart';

/// The native decoders copy rows without bounds checks: what a page view
/// asks them for has to lie in the image they measured.
void main() {
  test('a whole page is decoded whole, turned to fit or not', () {
    // A wide page shown turned by 90 degrees used to ask for
    // (0, -600, 1400, 1400): the rotation is only applied when painting.
    expect(
      decodeRegion(srcRect: null, imageWidth: 2000, imageHeight: 1400),
      const Rect.fromLTWH(0, 0, 2000, 1400),
    );
  });

  test('a half split before Crop borders was turned on stays inside the '
      'cropped image', () {
    // Split at 2000 x 1400, then cropped to 1900 x 1340.
    expect(
      decodeRegion(
        srcRect: const Rect.fromLTWH(1000, 0, 1000, 1400),
        imageWidth: 1900,
        imageHeight: 1340,
      ),
      const Rect.fromLTRB(1000, 0, 1900, 1340),
    );
  });

  test('the halves of an odd width meet on a whole pixel', () {
    final first = decodeRegion(
      srcRect: const Rect.fromLTWH(0, 0, 1000.5, 1400),
      imageWidth: 2001,
      imageHeight: 1400,
    )!;
    final second = decodeRegion(
      srcRect: const Rect.fromLTWH(1000.5, 0, 1000.5, 1400),
      imageWidth: 2001,
      imageHeight: 1400,
    )!;
    expect(first.right, second.left);
    expect(first.left, 0);
    expect(second.right, 2001);
  });

  test('a region wholly outside the image decodes nothing', () {
    expect(
      decodeRegion(
        srcRect: const Rect.fromLTWH(2000, 0, 500, 1400),
        imageWidth: 1900,
        imageHeight: 1400,
      ),
      isNull,
    );
  });
}
