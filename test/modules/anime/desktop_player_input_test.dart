import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/utils/desktop_player_input.dart';

void main() {
  group('VideoClickHandler', () {
    late DateTime now;
    late int clicks;
    late int doubleClicks;
    late VideoClickHandler handler;

    setUp(() {
      now = DateTime(2026);
      clicks = 0;
      doubleClicks = 0;
      handler = VideoClickHandler(
        onClick: () => clicks++,
        onDoubleClick: () => doubleClicks++,
        now: () => now,
      );
    });
    tearDown(() => handler.dispose());

    testWidgets('a click toggles playback once the window has passed', (
      tester,
    ) async {
      handler.clickUp();
      await tester.pump(kDoubleTapTimeout - const Duration(milliseconds: 1));
      expect(clicks, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(clicks, 1);
      expect(doubleClicks, 0);
    });

    testWidgets('a double click toggles fullscreen and never playback', (
      tester,
    ) async {
      handler.clickUp();
      await tester.pump(const Duration(milliseconds: 150));
      now = now.add(const Duration(milliseconds: 150));
      handler.clickUp();
      expect(doubleClicks, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(clicks, 0);
    });

    testWidgets('a third click is a click of its own', (tester) async {
      handler.clickUp();
      now = now.add(const Duration(milliseconds: 100));
      handler.clickUp();
      now = now.add(const Duration(milliseconds: 100));
      handler.clickUp();
      await tester.pump(const Duration(seconds: 1));
      expect(doubleClicks, 1);
      expect(clicks, 1);
    });

    testWidgets('two slow clicks are two clicks', (tester) async {
      handler.clickUp();
      await tester.pump(const Duration(milliseconds: 400));
      now = now.add(const Duration(milliseconds: 400));
      handler.clickUp();
      await tester.pump(const Duration(milliseconds: 400));
      expect(clicks, 2);
      expect(doubleClicks, 0);
    });

    testWidgets('dispose drops a pending click', (tester) async {
      handler.clickUp();
      handler.dispose();
      await tester.pump(const Duration(seconds: 1));
      expect(clicks, 0);
    });
  });

  test('the wheel steps the volume by its scroll delta', () {
    expect(volumeStepForScroll(const Offset(0, 20)), -5.0);
    expect(volumeStepForScroll(const Offset(0, -20)), 5.0);
    expect(volumeStepForScroll(const Offset(20, 0)), isNull);
    // What the handler used to read: a scroll event's delta is always zero.
    const event = PointerScrollEvent(scrollDelta: Offset(0, 20));
    expect(event.delta, Offset.zero);
    expect(volumeStepForScroll(event.scrollDelta), -5.0);
  });

  test('the volume goes up to the boost cap', () {
    expect(nextPlayerVolume(100, 5, maxVolume: 130), 105);
    expect(nextPlayerVolume(128, 5, maxVolume: 130), 130);
    expect(nextPlayerVolume(100, 5), 100);
    expect(nextPlayerVolume(3, -5, maxVolume: 130), 0);
  });

  group('muteToggleVolume', () {
    test('unmuting gives back the level before the mute', () {
      final player = Object();
      expect(muteToggleVolume(player, 30), 0);
      // Whatever widget asks next, the button after the controls came back
      // or the M key, the level is the player's.
      expect(muteToggleVolume(player, 0), 30);
    });

    test('a level above 100 is given back too', () {
      final player = Object();
      expect(muteToggleVolume(player, 125), 0);
      expect(muteToggleVolume(player, 0), 125);
    });

    test('full volume when the level before is not known', () {
      final player = Object();
      expect(muteToggleVolume(player, 0), 100);
      expect(muteToggleVolume(player, 40), 0);
      expect(muteToggleVolume(player, 0), 40);
      // Given back once: a volume slid down to zero afterwards is not a mute.
      expect(muteToggleVolume(player, 0), 100);
    });

    test('each player keeps its own level', () {
      final a = Object();
      final b = Object();
      muteToggleVolume(a, 20);
      muteToggleVolume(b, 70);
      expect(muteToggleVolume(a, 0), 20);
      expect(muteToggleVolume(b, 0), 70);
    });
  });

  test('the desktop controls change episode through the page', () {
    // The page's pushToNewEpisode pauses the old player, retires its surface
    // and says the route is replaced, not left (so fullscreen stays).
    final source = File('lib/modules/anime/widgets/desktop.dart')
        .readAsStringSync();
    expect(source, isNot(contains('pushReplacementMangaReaderView')));
    expect(source, contains('widget.openEpisode('));
  });
}
