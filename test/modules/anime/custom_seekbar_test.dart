import 'dart:async';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/widgets/custom_seekbar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shiori/shiori.dart';

const _length = Duration(minutes: 24);

class _FakeStream extends Fake implements PlayerStream {
  // Closed in the tear-down.
  // ignore: close_sinks
  final positions = StreamController<Duration>.broadcast();

  @override
  Stream<Duration> get position => positions.stream;
  @override
  Stream<Duration> get duration => const Stream.empty();
  @override
  Stream<Duration> get buffer => const Stream.empty();
}

/// What the seek bar reads of a player, and the seeks it asks for.
class _FakePlayer extends Fake implements Player {
  final fakeStream = _FakeStream();
  final seeks = <Duration>[];

  @override
  PlayerState get state => const PlayerState(duration: _length);
  @override
  PlayerStream get stream => fakeStream;
  @override
  Future<void> seek(Duration duration) async => seeks.add(duration);
}

void main() {
  late _FakePlayer player;
  late ValueNotifier<List<(String, int)>> chapterMarks;

  setUp(() {
    player = _FakePlayer();
    chapterMarks = ValueNotifier(const []);
  });
  tearDown(() {
    chapterMarks.dispose();
    player.fakeStream.positions.close();
  });

  Future<void> pumpBar(
    WidgetTester tester, {
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildShioriTheme(
        brightness: Brightness.dark,
        colors: FlexColor.schemesList[2].dark,
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.phone,
      ),
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: CustomSeekBar(player: player, chapterMarks: chapterMarks),
            ),
          ),
        ),
      ),
    ),
  );

  double sliderValue(WidgetTester tester) =>
      tester.widget<Slider>(find.byType(Slider)).value;

  /// Taps the track [fraction] of the way from its left end.
  Future<void> tapTrack(WidgetTester tester, double fraction) async {
    final rect = tester.getRect(find.byType(Slider));
    // The track is inset by half the thumb (5 px) at each end.
    const inset = 5.0;
    await tester.tapAt(
      Offset(
        rect.left + inset + (rect.width - 2 * inset) * fraction,
        rect.center.dy,
      ),
    );
    await tester.pump();
  }

  group('after a scrub', () {
    testWidgets('the bar follows playback again once the seek has landed', (
      tester,
    ) async {
      await pumpBar(tester);
      await tapTrack(tester, 0.5);
      final target = player.seeks.single;
      expect(sliderValue(tester), target.inMilliseconds);

      // Playback goes on from where the seek landed.
      player.fakeStream.positions.add(target + const Duration(seconds: 1));
      await tester.pump();
      player.fakeStream.positions.add(target + const Duration(seconds: 5));
      await tester.pump();
      expect(
        sliderValue(tester),
        (target + const Duration(seconds: 5)).inMilliseconds,
      );
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a seek that lands elsewhere does not pin the bar', (
      tester,
    ) async {
      await pumpBar(tester);
      await tapTrack(tester, 0.5);
      final target = player.seeks.single;

      // The player stays far from the target: the target holds a moment,
      // then the player's own position wins.
      player.fakeStream.positions.add(const Duration(minutes: 1));
      await tester.pump();
      expect(sliderValue(tester), target.inMilliseconds);
      await tester.pump(const Duration(seconds: 1));
      expect(sliderValue(tester), const Duration(minutes: 1).inMilliseconds);
    });
  });

  testWidgets('reads left to right in a right-to-left language', (
    tester,
  ) async {
    await pumpBar(tester, direction: TextDirection.rtl);
    // A click a quarter of the way from the left seeks to a quarter, where
    // the track, the hover timecode and the marks put it.
    await tapTrack(tester, 0.25);
    expect(
      player.seeks.single.inMilliseconds / _length.inMilliseconds,
      closeTo(0.25, 0.01),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  group('pendingSeekTarget', () {
    const target = Duration(minutes: 10);

    test('keeps the target while dragging', () {
      expect(
        pendingSeekTarget(pending: target, position: target, dragging: true),
        target,
      );
    });

    test('keeps the target until a position near it arrives', () {
      expect(
        pendingSeekTarget(
          pending: target,
          position: const Duration(minutes: 3),
          dragging: false,
        ),
        target,
      );
      expect(
        pendingSeekTarget(
          pending: target,
          position: target + const Duration(seconds: 1),
          dragging: false,
        ),
        isNull,
      );
    });
  });
}
