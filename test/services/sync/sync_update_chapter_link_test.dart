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
import 'package:mangayomi/services/sync/sync_entity_applier.dart';

/// A pulled update is listed in the Updates tab only through its link to the
/// chapter it names, so it must be linked to that chapter.
void main() {
  late Directory directory;
  late Isar database;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mangayomi-sync-update-');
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
      name: 'sync_update_chapter_link_test',
    );
    app.isar = database;
  });

  tearDown(() async {
    await database.close(deleteFromDisk: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  const manga = {
    'clientId': 1,
    'source': 'Demo',
    'link': '/series',
    'itemType': 'MANGA',
    'name': 'Series',
    'updatedAt': 5,
  };
  Map<String, dynamic> chapter(int clientId, String name, String url) => {
    'clientId': clientId,
    'mangaClientId': 1,
    'name': name,
    'url': url,
    'updatedAt': 5,
  };
  const update = {
    'clientId': 9,
    'mangaClientId': 1,
    'chapterName': 'Ch 5',
    'date': 1,
    'updatedAt': 5,
  };

  String? linkedChapterName() {
    final stored = database.updates.where().findFirstSync()!;
    stored.chapter.loadSync();
    return stored.chapter.value?.name;
  }

  test('an update is linked to the chapter it names', () async {
    await const SyncEntityApplier().apply({
      'manga': [manga],
      'chapters': [chapter(4, 'Ch 4', 'u4'), chapter(5, 'Ch 5', 'u5')],
      'updates': [update],
    });

    expect(linkedChapterName(), 'Ch 5');
  });

  test(
    'an update that came before its chapter gets the link with it',
    () async {
      // A first sync pages every chapter but only a few updates.
      await const SyncEntityApplier().apply({
        'manga': [manga],
        'updates': [update],
      });
      expect(linkedChapterName(), isNull);

      await const SyncEntityApplier().apply({
        'chapters': [chapter(5, 'Ch 5', 'u5')],
      });

      expect(linkedChapterName(), 'Ch 5');
    },
  );
}
