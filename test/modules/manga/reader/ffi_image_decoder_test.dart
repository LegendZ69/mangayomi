import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/ffi_image_decoder.dart';

/// No such file: every job fails at once in the decoder isolate, with or
/// without the native library, in the order the isolate was sent them.
const _missing = '/nonexistent/mangayomi/page.jpg';

DecodeParams _region(int sampleSize) => DecodeParams(
  filePath: _missing,
  left: 0,
  top: 0,
  right: 8,
  bottom: 8,
  sampleSize: sampleSize,
);

void main() {
  late FfiImageDecoder decoder;

  setUp(() => decoder = FfiImageDecoder());
  tearDown(() => decoder.stop());

  test('a page waiting for its size is sent before queued tile decodes, '
      'the newest tile first', () async {
    await decoder.start();
    final done = <String>[];
    Future<void> track(String name, Future<Object?> job) =>
        job.then((_) => done.add(name));

    final jobs = [
      // Three run at once: these take every slot.
      track('busy 1', decoder.decodeRegionAsync(_region(4))),
      track('busy 2', decoder.decodeRegionAsync(_region(4))),
      track('busy 3', decoder.decodeRegionAsync(_region(4))),
      // These wait.
      track('older tile', decoder.decodeRegionAsync(_region(1))),
      track('newer tile', decoder.decodeRegionAsync(_region(1))),
      track('size', decoder.getImageDimensionsAsync(_missing)),
    ];
    await Future.wait(jobs);

    expect(done.sublist(3), ['size', 'newer tile', 'older tile']);
  });

  test('releasing the decoders kept for recent pages completes, started '
      'or not', () async {
    await decoder.releaseAll();

    await decoder.start();
    expect(await decoder.getImageDimensionsAsync(_missing), isNull);
    await decoder.releaseAll();
    // The isolate is still there for the next page.
    expect(await decoder.getImageDimensionsAsync(_missing), isNull);
  });
}
