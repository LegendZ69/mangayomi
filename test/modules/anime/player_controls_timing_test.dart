import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/utils/player_controls_timing.dart';

void main() {
  group('controlsHideDelay', () {
    test('unset keeps 3 s, and 4 s on the TV controls', () {
      expect(
        controlsHideDelay(seconds: null, tv: false),
        const Duration(seconds: 3),
      );
      expect(
        controlsHideDelay(seconds: null, tv: true),
        const Duration(seconds: 4),
      );
    });

    test('a chosen delay is the same everywhere', () {
      expect(
        controlsHideDelay(seconds: 8, tv: false),
        const Duration(seconds: 8),
      );
      expect(
        controlsHideDelay(seconds: 8, tv: true),
        const Duration(seconds: 8),
      );
    });

    test('a zero or negative value from an edited backup is the default', () {
      expect(
        controlsHideDelay(seconds: 0, tv: false),
        const Duration(seconds: 3),
      );
      expect(
        controlsHideDelay(seconds: -5, tv: true),
        const Duration(seconds: 4),
      );
    });

    test('both defaults are among the choices Settings offers', () {
      expect(playerControlsHideDelayChoices, containsAll([3, 4]));
    });
  });

  group('isEchoTap', () {
    final revealedAt = DateTime(2026, 1, 1, 12);

    test('a tap 200 ms after the one that showed the controls is its echo', () {
      expect(
        isEchoTap(
          revealedAt: revealedAt,
          now: revealedAt.add(const Duration(milliseconds: 200)),
        ),
        isTrue,
      );
    });

    test('a tap 500 ms later is meant', () {
      expect(
        isEchoTap(
          revealedAt: revealedAt,
          now: revealedAt.add(const Duration(milliseconds: 500)),
        ),
        isFalse,
      );
    });

    test('nothing is an echo when no tap showed the controls', () {
      expect(isEchoTap(revealedAt: null, now: revealedAt), isFalse);
    });

    test('a clock set back is not taken for an echo', () {
      expect(
        isEchoTap(
          revealedAt: revealedAt,
          now: revealedAt.subtract(const Duration(milliseconds: 100)),
        ),
        isFalse,
      );
    });
  });
}
