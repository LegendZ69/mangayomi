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
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/services/sync/sync_entity_applier.dart';

/// A pulled row this device does not know by clientId is matched to a local
/// one by what makes it the same: for a title its source, link and type, for
/// a history its series.
void main() {
  late Directory directory;
  late Isar database;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mangayomi-sync-match-');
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
      name: 'sync_entity_matching_test',
    );
    app.isar = database;
  });

  tearDown(() async {
    await database.close(deleteFromDisk: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Map<String, dynamic> manga(int clientId, String source, int updatedAt) => {
    'clientId': clientId,
    'source': source,
    'link': '/manga/solo-leveling/',
    'itemType': 'MANGA',
    'name': 'Solo Leveling ($source)',
    'updatedAt': updatedAt,
  };
  Map<String, dynamic> chapter(int clientId, String url) => {
    'clientId': clientId,
    'mangaClientId': 1,
    'name': 'Ch $clientId',
    'url': url,
    'updatedAt': 5,
  };
  Map<String, dynamic> history(int clientId, int chapter, int updatedAt) => {
    'clientId': clientId,
    'mangaClientId': 1,
    'chapterClientId': chapter,
    'itemType': 'MANGA',
    'date': updatedAt,
    'updatedAt': updatedAt,
  };

  test('the same link from another source is another title', () async {
    await const SyncEntityApplier().apply({
      'manga': [manga(1, 'A', 5)],
    });
    await const SyncEntityApplier().apply({
      'manga': [manga(2, 'B', 10)],
    });

    final all = database.mangas.where().findAllSync();
    expect([for (final m in all) (m.clientId, m.source)], [(1, 'A'), (2, 'B')]);
  });

  test('the same title added apart is still adopted', () async {
    await const SyncEntityApplier().apply({
      'manga': [manga(1, 'A', 5)],
    });
    await const SyncEntityApplier().apply({
      'manga': [manga(2, 'A', 10)],
    });

    final all = database.mangas.where().findAllSync();
    expect([for (final m in all) (m.clientId, m.source)], [(2, 'A')]);
  });

  test('a series read on two devices keeps one history', () async {
    await const SyncEntityApplier().apply({
      'manga': [manga(1, 'A', 5)],
      'chapters': [chapter(11, '/c1'), chapter(13, '/c3')],
      'histories': [history(21, 11, 5)],
    });
    // The other device started the same series at another chapter, later.
    await const SyncEntityApplier().apply({
      'histories': [history(22, 13, 10)],
    });

    final histories = database.historys.where().findAllSync();
    expect(histories, hasLength(1));
    histories.single.chapter.loadSync();
    expect(histories.single.chapter.value?.name, 'Ch 13');

    // And an older one changes nothing.
    await const SyncEntityApplier().apply({
      'histories': [history(23, 11, 7)],
    });
    expect(database.historys.where().findAllSync().single.clientId, 22);
  });

  test('a chapter by name is the oldest of that name, read or not', () {
    database.writeTxnSync(() {
      database.chapters.putSync(
        Chapter(id: 1, mangaId: 1, name: 'Ch 1', isRead: true),
      );
      database.chapters.putSync(Chapter(id: 2, mangaId: 1, name: 'Ch 1'));
      database.chapters.putSync(Chapter(id: 3, mangaId: 2, name: 'Ch 1'));
    });

    expect(chapterRepository.findByMangaIdAndName(1, 'Ch 1')?.id, 1);
    expect(chapterRepository.findByMangaIdAndName(2, 'Ch 1')?.id, 3);
    expect(chapterRepository.findByMangaIdAndName(1, 'Ch 2'), isNull);
  });
}
