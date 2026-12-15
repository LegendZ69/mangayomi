import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

/// The settings row syncs as one unit and the newest updatedAt wins, so only a
/// change to what sync sends may stamp it. A cookie or a page index written on
/// a device that has not synced yet would otherwise make its stale row undo a
/// change made on another device.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('settings_repository');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'settings_repository_${directory.path.hashCode}',
    );
    isar.writeTxnSync(
      () => isar.settings.putSync(
        Settings()
          ..themeIsDark = true
          ..updatedAt = 10,
      ),
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  int? stamp() => isar.settings.getSync(227)!.updatedAt;

  test('cookies and this device\'s lists do not stamp the row', () async {
    await settingsRepository.update(
      (s) => s
        ..cookiesList = [MCookie(host: 'a', cookie: 'b')]
        ..userAgent = 'agent'
        ..chapterPageIndexList = [ChapterPageIndex(chapterId: 1, index: 4)]
        ..downloadQueueOrder = [3, 1],
    );

    expect(stamp(), 10);
    final stored = isar.settings.getSync(227)!;
    expect(stored.cookiesList!.single.host, 'a');
    expect(stored.chapterPageIndexList!.single.index, 4);
  });

  test('the torrent server\'s port does not stamp the row', () async {
    // A new port each session: playing a torrent is not a settings change.
    await settingsRepository.update((s) => s.btServerPort = 4321);

    expect(stamp(), 10);
    expect(isar.settings.getSync(227)!.btServerPort, 4321);
  });

  test('a settings change stamps the row', () async {
    await settingsRepository.update((s) => s.themeIsDark = false);

    expect(stamp(), greaterThan(10));
  });

  test(
    'save stamps only a settings change, keeping the row\'s stamp',
    () async {
      // A copy held from before the row was last stamped.
      final held = isar.settings.getSync(227)!..updatedAt = 3;

      await settingsRepository.save(held..userAgent = 'agent');
      expect(stamp(), 10);

      await settingsRepository.save(held..themeIsDark = false);
      expect(stamp(), greaterThan(10));
    },
  );
}
