import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/utils/player_lifecycle.dart';

void main() {
  test('episode replacement preserves desktop fullscreen', () {
    expect(
      shouldExitDesktopFullscreenOnDispose(
        isDesktop: true,
        isFullscreen: true,
        isEpisodeReplacement: true,
      ),
      isFalse,
    );
  });

  test('leaving the player exits desktop fullscreen', () {
    expect(
      shouldExitDesktopFullscreenOnDispose(
        isDesktop: true,
        isFullscreen: true,
        isEpisodeReplacement: false,
      ),
      isTrue,
    );
  });

  test('Windows allows configurable hardware accelerated video output', () {
    expect(
      shouldUseHardwareAcceleratedVideoOutput(
        userEnabled: true,
        isWindows: true,
      ),
      isTrue,
    );
    expect(
      shouldUseHardwareAcceleratedVideoOutput(
        userEnabled: false,
        isWindows: true,
      ),
      isFalse,
    );
  });

  test('surface is hidden before waiting for the raster thread', () async {
    final events = <String>[];
    await retirePlaybackSurface(
      hideSurface: () => events.add('hidden'),
      waitForFrame: () async => events.add('frame'),
      rasterDrainDelay: Duration.zero,
    );
    expect(events, ['hidden', 'frame']);
  });

  test('player disposal waits for listener cancellation', () async {
    final cancellation = Completer<void>();
    var disposeCalls = 0;
    final cleanup = disposePlaybackSession(
      listenerCancellations: [cancellation.future],
      disposePlayer: () async => disposeCalls++,
    );
    await Future<void>.delayed(Duration.zero);
    expect(disposeCalls, 0);
    cancellation.complete();
    await cleanup;
    expect(disposeCalls, 1);
  });

  test('player is disposed even when cancellation fails', () async {
    var disposeCalls = 0;
    await expectLater(
      disposePlaybackSession(
        listenerCancellations: [Future<void>.error(StateError('failed'))],
        disposePlayer: () async => disposeCalls++,
      ),
      throwsStateError,
    );
    expect(disposeCalls, 1);
  });

  group('an end that came early', () {
    bool early(Duration position, Duration total, int seenPercent) =>
        playbackEndedEarly(
          position: position,
          total: total,
          seenPercent: seenPercent,
        );
    const total = Duration(minutes: 24);

    test('data that ran out mid-episode is not the end', () {
      expect(early(const Duration(minutes: 6), total, 85), isTrue);
      expect(early(Duration.zero, total, 85), isTrue);
    });

    test('the real end is, with the last position a little short', () {
      expect(early(total, total, 85), isFalse);
      expect(
        early(const Duration(minutes: 23, seconds: 59), total, 85),
        isFalse,
      );
      expect(
        early(const Duration(minutes: 23, seconds: 59), total, 100),
        isFalse,
      );
    });

    test('an end in the part that marks the episode seen anyway counts', () {
      expect(early(const Duration(minutes: 21), total, 85), isFalse);
      expect(early(const Duration(minutes: 20), total, 85), isTrue);
      expect(early(const Duration(minutes: 21), total, 100), isTrue);
    });

    test('a video of unknown length ends when it says so', () {
      expect(early(Duration.zero, Duration.zero, 85), isFalse);
    });
  });

  group('a seek stays inside the video', () {
    const length = Duration(minutes: 24);

    test('a step back past the start stops at the start', () {
      expect(
        clampSeekTarget(const Duration(seconds: 4 - 10), length),
        Duration.zero,
      );
    });

    test('a step past the end stops at the end', () {
      expect(
        clampSeekTarget(const Duration(minutes: 23, seconds: 58 + 10), length),
        length,
      );
    });

    test('a target inside is kept', () {
      const target = Duration(minutes: 3);
      expect(clampSeekTarget(target, length), target);
    });

    test('an unknown length is no ceiling, and zero still the floor', () {
      const target = Duration(minutes: 3);
      expect(clampSeekTarget(target, Duration.zero), target);
      expect(
        clampSeekTarget(const Duration(seconds: -6), Duration.zero),
        Duration.zero,
      );
    });
  });

  group('progress is saved while playing', () {
    bool due(Duration since, {Duration? position, Duration? total}) =>
        playbackProgressSaveDue(
          sinceLastSave: since,
          position: position ?? const Duration(minutes: 5),
          total: total ?? const Duration(minutes: 24),
        );

    test('once per interval', () {
      expect(due(const Duration(seconds: 29)), isFalse);
      expect(due(const Duration(seconds: 30)), isTrue);
    });

    test('never before the video has loaded and moved', () {
      const long = Duration(minutes: 2);
      expect(due(long, total: Duration.zero), isFalse);
      expect(due(long, position: Duration.zero), isFalse);
    });
  });

  test('a torrent is opened again only when nothing has loaded', () {
    expect(shouldReopenTorrentStream(loadedDuration: Duration.zero), isTrue);
    expect(
      shouldReopenTorrentStream(loadedDuration: const Duration(minutes: 24)),
      isFalse,
    );
  });

  group('the last player to leave', () {
    test('is not the one replaced by a player already up', () {
      final players = LivePlayers()..enter();
      players.enter();
      expect(players.leave(), isFalse);
      expect(players.leave(), isTrue);
    });

    test('is the one replaced when the next starts after it left', () {
      final players = LivePlayers()..enter();
      expect(players.leave(), isTrue);
      players.enter();
      expect(players.leave(), isTrue);
    });
  });

  group('the remembered volume', () {
    test('starts from the setting', () {
      expect(RememberedPlayerVolume().initial(70), 70);
      expect(RememberedPlayerVolume().initial(null), isNull);
    });

    test('is the last player\'s, before it reaches the setting', () {
      final volume = RememberedPlayerVolume()..remember(30);
      expect(volume.initial(100), 30);
    });
  });
}
