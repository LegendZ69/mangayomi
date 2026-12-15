import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/providers/sync_providers.dart';
import 'package:mangayomi/services/sync/sync_change_collector.dart';

/// The `since` a sync keeps is stamped by the other end when the sync ends,
/// and the next sync uploads the rows changed since: a chapter read here
/// while a sync ran was never uploaded.
void main() {
  late Directory directory;
  late Isar database;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mangayomi-sync-edits-');
    database = await Isar.open(
      [
        CategorySchema,
        ChangedPartSchema,
        MangaSchema,
        ChapterSchema,
        HistorySchema,
        SettingsSchema,
        SourceSchema,
        TrackSchema,
        UpdateSchema,
      ],
      directory: directory.path,
      name: 'sync_edits_during_sync_test',
    );
    app.isar = database;
    await database.writeTxn(() async {
      await database.settings.put(Settings()..updatedAt = 1);
      final mangaId = await database.mangas.put(
        Manga(
            source: 'Demo',
            author: null,
            artist: null,
            genre: null,
            imageUrl: null,
            lang: null,
            link: '/series',
            name: 'Series',
            status: Status.unknown,
            description: null,
            sourceId: null,
          )
          ..clientId = 1
          ..updatedAt = 1,
      );
      await database.chapters.put(
        Chapter(mangaId: mangaId, name: 'Ch 1')
          ..clientId = 11
          ..url = '/c1'
          ..updatedAt = 1,
      );
    });
  });

  tearDown(() async {
    await database.close(deleteFromDisk: true);
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('a chapter read while a sync ran goes with the next one', () async {
    final notifier = Synching();
    final first = ChangedRows.collect(SyncPreference(since: 0), notifier);
    expect([for (final c in first.chapters) c['clientId']], [11]);

    // Read while the requests are under way.
    await database.writeTxn(() async {
      final chapter = (await database.chapters.where().findFirst())!
        ..isRead = true
        ..updatedAt = DateTime.now().millisecondsSinceEpoch;
      await database.chapters.put(chapter);
    });
    // The other end answers once it is done, a moment later.
    final syncedAt = DateTime.now().millisecondsSinceEpoch + 1000;

    final next = ChangedRows.collect(
      SyncPreference(since: first.sinceAfter(syncedAt)),
      notifier,
    );
    expect([for (final c in next.chapters) c['isRead']], [true]);
  });
}
