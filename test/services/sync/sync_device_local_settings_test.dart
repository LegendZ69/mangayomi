import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/sync/sync_change_collector.dart';
import 'package:mangayomi/services/sync/sync_entity_applier.dart';

/// The volume and brightness the player remembers are this device's: a
/// desktop keeps mpv's 0-100 volume and a phone its 0-1 system volume in the
/// same field, so neither is sent nor taken.
void main() {
  late Directory directory;
  late Isar database;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mangayomi-sync-local-');
    database = await Isar.open(
      [
        CategorySchema,
        MangaSchema,
        ChapterSchema,
        HistorySchema,
        SettingsSchema,
        SourceSchema,
        TrackSchema,
        UpdateSchema,
      ],
      directory: directory.path,
      name: 'sync_device_local_settings_test',
    );
    app.isar = database;
    // A desktop, its player last at 70 of mpv's 100.
    await database.writeTxn(
      () => database.settings.put(
        Settings()
          ..playerVolume = 70
          ..playerBrightness = 0.8
          ..updatedAt = 10,
      ),
    );
  });

  tearDown(() async {
    await database.close(deleteFromDisk: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('what the player last had is not sent', () {
    final sent = ChangedRows.collectAll(forcedUpdatedAt: 20).settings!;
    final data = sent['data'] as Map<String, dynamic>;

    expect(data.containsKey('playerVolume'), isFalse);
    expect(data.containsKey('playerBrightness'), isFalse);
    // The setting that asks for it is one, and goes.
    expect(data.containsKey('rememberPlayerVolume'), isTrue);
  });

  test('settings from a phone leave this device\'s volume alone', () async {
    // As an older phone still sends them: its system volume, 0 to 1.
    final fromPhone = jsonDecode(
      jsonEncode(
        (Settings()
              ..playerVolume = 0.4
              ..playerBrightness = 0.2
              ..rememberPlayerVolume = true)
            .toJson(),
      ),
    ) as Map<String, dynamic>;

    final applied = await const SyncEntityApplier().apply({
      'settings': {'data': fromPhone, 'updatedAt': 30},
    });

    expect(applied, isTrue);
    final settings = settingsRepository.current;
    expect(settings.rememberPlayerVolume, isTrue);
    expect(settings.playerVolume, 70);
    expect(settings.playerBrightness, 0.8);
  });

  group('what belongs to one device', () {
    // Distinct values for every device-local setting: folders picked here,
    // the lock and backup password this device has, and state keyed by its
    // own database ids.
    Settings device(String tag, int n) => Settings()
      ..localFolders = ['/$tag/local']
      ..namedLocalFolders = [LocalFolder(name: tag, path: '/$tag/named')]
      ..downloadLocalFolderName = tag
      ..askDownloadDestination = n.isEven
      ..androidProxyServer = '$tag:8080'
      ..jrePath = '/$tag/jre'
      ..extensionServerPath = '/$tag/server'
      ..updatesLastSeenAt = n
      ..libraryLastCategoryIdMangas = n
      ..libraryLastCategoryIdAnime = n
      ..libraryLastCategoryIdNovel = n
      ..playerVolume = n.toDouble()
      ..playerBrightness = n / 10
      ..downloadLocation = '/$tag/Manga'
      ..autoBackupLocation = '/$tag/Backups'
      ..externalBrowser = '$tag.desktop'
      ..appLockEnabled = n.isEven
      ..appLockDelayMinutes = n
      ..backupEncryptionEnabled = n.isEven
      ..userAgent = 'UA $tag'
      ..chapterPageIndexList = [ChapterPageIndex(chapterId: n, index: n)]
      ..sortChapterList = [SortChapter(mangaId: n, index: 2, reverse: true)]
      ..chapterFilterDownloadedList = [
        ChapterFilterDownloaded(mangaId: n, type: 1),
      ]
      ..chapterFilterUnreadList = [ChapterFilterUnread(mangaId: n, type: 1)]
      ..chapterFilterBookmarkedList = [
        ChapterFilterBookmarked(mangaId: n, type: 1),
      ]
      ..filterScanlatorList = [
        FilterScanlator(mangaId: n, scanlators: [tag]),
      ]
      ..personalReaderModeList = [PersonalReaderMode(mangaId: n)]
      ..personalPageModeList = [PersonalPageMode(mangaId: n)]
      ..autoScrollPages = [AutoScrollPages(mangaId: n)]
      ..chapterNumberDisplayMangaIds = [n]
      ..updateErrorsList = [UpdateError(mangaId: n, name: tag)]
      ..downloadQueueOrder = [n]
      ..downloadNewChaptersCategories = [n]
      ..downloadNewChaptersExcludedCategories = [n + 1]
      ..btServerAddress = '127.0.0.$n'
      ..btServerPort = 4000 + n
      ..installedCommitSha = 'sha-$tag-$n'
      ..installedCommitVersion = '0.9.$n'
      ..dismissedCommitSha = 'dismissed-$tag-$n';

    Future<void> store(Settings settings) =>
        database.writeTxn(() => database.settings.put(settings));

    test('none of it is sent', () async {
      await store(device('here', 2)..updatedAt = 10);

      final sent = ChangedRows.collectAll(forcedUpdatedAt: 20).settings!;
      final data = sent['data'] as Map<String, dynamic>;

      for (final key in deviceLocalSettingsKeys) {
        expect(data.containsKey(key), isFalse, reason: key);
      }
      expect(data.containsKey('downloadLocation'), isFalse);
      expect(data.containsKey('chapterPageIndexList'), isFalse);
      expect(data.containsKey('btServerPort'), isFalse);
    });

    test('settings from another device leave all of it alone', () async {
      final here = device('here', 2)..updatedAt = 10;
      await store(here);
      final expected = jsonDecode(jsonEncode(here.toJson())) as Map;
      // As an older device still sends them.
      final fromThere = jsonDecode(
        jsonEncode((device('there', 7)..showNSFW = true).toJson()),
      ) as Map<String, dynamic>;

      final applied = await const SyncEntityApplier().apply({
        'settings': {'data': fromThere, 'updatedAt': 30},
      });

      expect(applied, isTrue);
      final settings = settingsRepository.current;
      // What is not this device's is taken.
      expect(settings.showNSFW, isTrue);
      expect(settings.downloadLocation, '/here/Manga');
      expect(settings.appLockEnabled, isTrue);
      expect(settings.chapterPageIndexList!.single.chapterId, 2);
      // Where this device's torrent server listens, not the other's.
      expect(settings.btServerPort, 4002);
      expect(settings.btServerAddress, '127.0.0.2');
      final stored = jsonDecode(jsonEncode(settings.toJson())) as Map;
      for (final key in deviceLocalSettingsKeys) {
        expect(stored[key], expected[key], reason: key);
      }
    });
  });
}
