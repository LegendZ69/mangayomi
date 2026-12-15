import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/anime/utils/playback_speed_memory.dart';
import 'package:mangayomi/modules/more/settings/player/providers/player_state_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

void main() {
  group('startSpeed', () {
    test('off, the default speed', () {
      expect(startSpeed(remember: false, saved: 1.5, fallback: 1.25), 1.25);
    });

    test('on with nothing kept yet, the default speed', () {
      expect(startSpeed(remember: true, saved: null, fallback: 1.25), 1.25);
    });

    test('on, the speed the last episode ended with', () {
      expect(startSpeed(remember: true, saved: 1.75, fallback: 1.0), 1.75);
    });

    test('a kept speed out of range is brought back into it', () {
      expect(startSpeed(remember: true, saved: 16, fallback: 1.0), 3.0);
      expect(startSpeed(remember: true, saved: 0.1, fallback: 1.0), 0.25);
    });

    test('a kept speed that cannot play is ignored', () {
      expect(startSpeed(remember: true, saved: 0, fallback: 1.0), 1.0);
      expect(startSpeed(remember: true, saved: double.nan, fallback: 1), 1);
    });
  });

  group('kept in the settings', () {
    late Directory directory;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      // The binding answers every request with a 400; step out of it for the
      // one download Isar needs.
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = overrides;
      }
    });

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('playback_speed');
      isar = await Isar.open(
        [SettingsSchema, SourceSchema],
        directory: directory.path,
        name: 'speed_${directory.path.hashCode}',
      );
      isar.writeTxnSync(() => isar.settings.putSync(Settings()));
    });

    tearDown(() async {
      PlaybackSpeedMemory.forget();
      await isar.close(deleteFromDisk: true);
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    Future<void> writes() => settingsRepository.transaction(() {});

    // A player's speed, as anime_player_view keeps it.
    PlaybackSpeedMemory player(ValueNotifier<double> speed) {
      addTearDown(speed.dispose);
      return PlaybackSpeedMemory(speed);
    }

    test('off by default, and nothing is kept', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(rememberPlayerSpeedStateProvider), isFalse);

      final speed = ValueNotifier(1.0);
      final memory = player(speed);
      expect(memory.start(1.0), 1.0);
      speed.value = 2.0;
      memory.save(2.0);
      await writes();
      expect(settingsRepository.current.playerSpeed, isNull);
      expect(player(ValueNotifier(1.0)).start(1.0), 1.0);
    });

    test('on, the next episode starts where the last one ended', () async {
      final first = ProviderContainer();
      first.read(rememberPlayerSpeedStateProvider.notifier).set(true);
      await writes();
      first.dispose();

      final speed1 = ValueNotifier(1.0);
      final episode1 = player(speed1);
      speed1.value = episode1.start(1.0);
      expect(speed1.value, 1.0);
      speed1.value = 1.5;
      episode1.save(speed1.value);
      await writes();
      expect(settingsRepository.current.playerSpeed, 1.5);

      // A new session: nothing in memory, the settings carry it.
      PlaybackSpeedMemory.forget();
      expect(player(ValueNotifier(1.0)).start(1.0), 1.5);
    });

    test('the next episode starts before the last one is closed', () async {
      isar.writeTxnSync(
        () => isar.settings.putSync(
          isar.settings.getSync(227)!..rememberPlayerSpeed = true,
        ),
      );
      final speed1 = ValueNotifier(1.0);
      final episode1 = player(speed1);
      speed1.value = episode1.start(1.0);
      speed1.value = 1.5;

      // Autoplay: the next player starts while the last is still alive.
      final speed2 = ValueNotifier(1.0);
      final episode2 = player(speed2);
      speed2.value = episode2.start(1.0);
      expect(speed2.value, 1.5);
      speed2.value = 2.0;

      // The first one closes last, and does not put back its own speed.
      episode1.save(speed1.value);
      await writes();
      expect(settingsRepository.current.playerSpeed, 2.0);
    });

    test('a player closed before it started keeps the kept speed', () async {
      isar.writeTxnSync(
        () => isar.settings.putSync(
          isar.settings.getSync(227)!
            ..rememberPlayerSpeed = true
            ..playerSpeed = 1.75,
        ),
      );
      // Still at its first 1x when closed during loading.
      player(ValueNotifier(1.0)).save(1.0);
      await writes();
      expect(settingsRepository.current.playerSpeed, 1.75);
    });

    test('a backup from before the option reads as off', () {
      final json =
          jsonDecode(jsonEncode(Settings().toJson())) as Map<String, dynamic>
            ..remove('rememberPlayerSpeed')
            ..remove('playerSpeed');
      final restored = Settings.fromJson(json);
      expect(restored.rememberPlayerSpeed ?? false, isFalse);
      expect(restored.playerSpeed, isNull);
    });

    test('both travel with the settings backup', () {
      final restored = Settings.fromJson(
        jsonDecode(
          jsonEncode(
            (Settings()
                  ..rememberPlayerSpeed = true
                  ..playerSpeed = 2
                  ..playerControlsHideDelay = 8)
                .toJson(),
          ),
        ) as Map<String, dynamic>,
      );
      expect(restored.rememberPlayerSpeed, isTrue);
      expect(restored.playerSpeed, 2.0);
      expect(restored.playerControlsHideDelay, 8);
    });
  });
}
