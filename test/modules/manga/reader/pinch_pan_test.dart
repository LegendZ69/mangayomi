import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/pinch_pan.dart';

/// Two fingers on a page move it as well as zoom it.
void main() {
  test('sliding two fingers without spreading them pans the page', () {
    // Used to stay at the start translation.
    expect(
      pinchTranslation(
        translateStart: const Offset(-300, -200),
        focalStart: const Offset(200, 400),
        focal: const Offset(300, 400),
        scaleRatio: 1,
      ),
      const Offset(-200, -200),
    );
  });

  test('the point under the fingers stays under them as they zoom', () {
    const translateStart = Offset(-300, -200);
    const focalStart = Offset(200, 400);
    const focal = Offset(260, 380);
    const ratio = 2.0;
    final translate = pinchTranslation(
      translateStart: translateStart,
      focalStart: focalStart,
      focal: focal,
      scaleRatio: ratio,
    );
    // The image point under the fingers at the start, in image pixels at
    // the start scale, lands under the fingers now.
    final imagePoint = focalStart - translateStart;
    expect(translate + imagePoint * ratio, focal);
  });
}
