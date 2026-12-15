import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/widgets/library_entry_utils.dart';
import 'package:material_ui/material_ui.dart';

Manga _manga(int id, List<int> cover) => Manga(
  id: id,
  source: 'local',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: '',
  link: '',
  name: 'Local',
  status: Status.unknown,
  description: '',
  sourceId: null,
  isLocalArchive: true,
  customCoverImage: cover,
);

/// A PNG of [width] x [height], encoded by the engine.
Future<Uint8List> _png(int width, int height, Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ui.Image> _decode(ImageProvider provider) {
  final done = Completer<ui.Image>();
  provider
      .resolve(ImageConfiguration.empty)
      .addListener(
        ImageStreamListener(
          (info, _) => done.complete(info.image),
          onError: (error, stack) => done.completeError(error, stack),
        ),
      );
  return done.future;
}

void main() {
  /// What a library tile is handed for [entry].
  Future<ImageProvider> resolve(WidgetTester tester, Manga entry) async {
    late ImageProvider image;
    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            image = resolveCoverImage(entry, ref);
            return const SizedBox();
          },
        ),
      ),
    );
    return image;
  }

  tearDown(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  testWidgets('the same cover read again is the same image to the cache', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () => _png(8, 12, const Color(0xFF336699)),
    ))!;
    // The database hands back a new list on every read.
    final first = await resolve(tester, _manga(1, Uint8List.fromList(bytes)));
    final again = await resolve(tester, _manga(1, Uint8List.fromList(bytes)));

    expect(first, isA<CustomCoverImage>());
    expect(again, first);
    expect(again.hashCode, first.hashCode);

    await tester.runAsync(() => _decode(first));
    final key = await again.obtainKey(ImageConfiguration.empty);
    expect(imageCache.containsKey(key), isTrue);
    // The cache is not handed the provider, which would have it keep the
    // encoded bytes of every cover it holds.
    expect(key, isNot(isA<ImageProvider>()));
  });

  testWidgets('another cover, or another entry, is another image', (
    tester,
  ) async {
    final (blue, red) = (await tester.runAsync(
      () async => (
        await _png(8, 12, const Color(0xFF336699)),
        await _png(8, 12, const Color(0xFF993333)),
      ),
    ))!;

    final first = await resolve(tester, _manga(1, blue));
    expect(await resolve(tester, _manga(1, red)), isNot(first));
    expect(await resolve(tester, _manga(2, blue)), isNot(first));
  });

  testWidgets('a page-sized cover is decoded at thumbnail size', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(
      () => _png(1200, 1800, const Color(0xFF336699)),
    ))!;
    final provider = await resolve(tester, _manga(1, bytes));

    final image = (await tester.runAsync(() => _decode(provider)))!;

    // Not the 1200x1800 it was stored at, and still the same shape.
    expect(image.width * image.height, lessThanOrEqualTo(480 * 720));
    expect(image.width / image.height, closeTo(1200 / 1800, 0.01));
  });

  testWidgets('a small cover is left at its own size', (tester) async {
    final bytes = (await tester.runAsync(
      () => _png(80, 120, const Color(0xFF336699)),
    ))!;
    final provider = await resolve(tester, _manga(1, bytes));

    final image = (await tester.runAsync(() => _decode(provider)))!;

    expect((image.width, image.height), (80, 120));
  });
}
