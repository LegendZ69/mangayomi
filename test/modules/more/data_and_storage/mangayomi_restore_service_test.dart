import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/backup_password_fallback.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/models/tracker_library_cache.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/backup_format.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/restore.dart';
import 'package:mangayomi/router/router.dart';

Manga _manga(
  String name, {
  int? id,
  String source = 'src',
  String lang = 'en',
  int? sourceId = 1,
  List<int>? categories,
}) => Manga(
  id: id,
  source: source,
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: lang,
  link: '/$name',
  name: name,
  status: Status.unknown,
  description: '',
  sourceId: sourceId,
  favorite: true,
  categories: categories,
);

/// The real one subscribes to the app's router, which these tests don't
/// build; restore only asks it to refresh.
class _NoRouterLocation extends RouterCurrentLocationState {
  @override
  String? build() => null;

  @override
  void refresh() {}
}

void main() {
  late Directory directory;
  late ProviderContainer container;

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
    directory = Directory.systemTemp.createTempSync('mangayomi_restore');
    isar = await Isar.open(
      [
        MangaSchema,
        ChangedPartSchema,
        ChapterSchema,
        CategorySchema,
        CustomButtonSchema,
        UpdateSchema,
        HistorySchema,
        DownloadSchema,
        SourceSchema,
        SettingsSchema,
        TrackPreferenceSchema,
        TrackSchema,
        SyncPreferenceSchema,
        SourcePreferenceSchema,
        SourcePreferenceStringValueSchema,
        BackupPasswordFallbackSchema,
        TrackerLibraryCacheSchema,
      ],
      directory: directory.path,
      name: 'mangayomi_restore_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()));
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        routerCurrentLocationStateProvider.overrideWith(_NoRouterLocation.new),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<void> restore(
    Map<String, dynamic> backup, {
    bool merge = false,
    Map<String, bool> categoryDecisions = const {},
  }) async {
    final provider = restoreBackupProvider(
      backup,
      merge: merge,
      categoryDecisions: categoryDecisions,
    );
    final sub = container.listen(provider, (_, _) {});
    try {
      await container.read(provider.future);
    } finally {
      sub.close();
    }
  }

  Map<String, dynamic> backupOf({
    List<Manga> manga = const [],
    List<Chapter>? chapters,
    List<Category>? categories,
    List<History>? history,
  }) => {
    'version': '2',
    'manga': [for (final m in manga) m.toJson()],
    if (chapters != null) 'chapters': [for (final c in chapters) c.toJson()],
    if (categories != null)
      'categories': [for (final c in categories) c.toJson()],
    if (history != null) 'history': [for (final h in history) h.toJson()],
    'settings': [Settings().toJson()],
  };

  group('replace', () {
    test('a backup without chapters takes the library\'s chapters, history '
        'and updates with it', () async {
      // Series #1 here and series #1 in a backup from another device are
      // different titles: this device's chapters used to land on the other.
      final local = _manga('Local', id: 1);
      final chapter = Chapter(id: 10, mangaId: 1, name: 'Local 1', url: '/l1');
      isar.writeTxnSync(() {
        isar.mangas.putSync(local);
        isar.chapters.putSync(chapter..manga.value = local);
        chapter.manga.saveSync();
        final history = History(
          itemType: ItemType.manga,
          chapterId: 10,
          mangaId: 1,
          date: '1000',
        )..chapter.value = chapter;
        isar.historys.putSync(history);
        history.chapter.saveSync();
        final update = Update(mangaId: 1, chapterName: 'Local 1', date: '1000')
          ..chapter.value = chapter;
        isar.updates.putSync(update);
        update.chapter.saveSync();
      });

      await restore(backupOf(manga: [_manga('Other', id: 1)]));

      expect(isar.mangas.getSync(1)?.name, 'Other');
      expect(isar.chapters.where().mangaIdEqualToAnyIsRead(1).countSync(), 0);
      expect(isar.historys.countSync(), 0);
      expect(isar.updates.countSync(), 0);
    });

    test('a backup without extensions keeps the installed ones, their '
        'preferences and the custom buttons', () async {
      isar.writeTxnSync(() {
        isar.sources.putSync(Source(id: 7, name: 'Ext', isAdded: true));
        isar.sourcePreferences.putSync(SourcePreference(sourceId: 7, key: 'k'));
        isar.customButtons.putSync(
          CustomButton(title: 'Skip', codePress: '', pos: 0),
        );
      });

      // What the default backup options write: no extensions section.
      await restore(backupOf(manga: [_manga('New', sourceId: 7)]));

      expect(isar.sources.getSync(7)?.name, 'Ext');
      expect(isar.sourcePreferences.countSync(), 1);
      expect(isar.customButtons.countSync(), 1);
    });

    test(
      'a backup without cookies keeps the sources\' login sessions',
      () async {
        final settings = isar.settings.getSync(227)!
          ..cookiesList = [MCookie(host: 'example.org', cookie: 'session=1')];
        isar.writeTxnSync(() => isar.settings.putSync(settings));

        // What a safety snapshot writes: the settings without their cookies.
        await restore({
          ...backupOf(),
          'settings': [Settings().toJson()..remove('cookiesList')],
        });

        expect(isar.settings.getSync(227)?.cookiesList?.map((c) => c.cookie), [
          'session=1',
        ]);
      },
    );

    test('a backup with extensions replaces them', () async {
      isar.writeTxnSync(
        () => isar.sources.putSync(Source(id: 7, name: 'Old', isAdded: true)),
      );

      await restore({
        ...backupOf(),
        'extensions': [Source(id: 8, name: 'New', isAdded: true).toJson()],
      });

      expect(isar.sources.where().findAllSync().map((s) => s.name), ['New']);
    });
  });

  group('merge', () {
    test('a deleted category conflict leaves the series out of the existing '
        'category', () async {
      final existing = Category(name: 'Reading', forItemType: ItemType.manga);
      isar.writeTxnSync(() => isar.categorys.putSync(existing));

      await restore(
        backupOf(
          manga: [
            _manga('New', id: 50, categories: [3]),
          ],
          categories: [
            Category(id: 3, name: 'Reading', forItemType: ItemType.manga),
          ],
        ),
        merge: true,
        categoryDecisions: {'Reading': false},
      );

      final merged = isar.mangas.where().findAllSync().single;
      expect(merged.categories, isEmpty);
    });

    test('a kept category conflict folds the series into it', () async {
      final existing = Category(name: 'Reading', forItemType: ItemType.manga);
      isar.writeTxnSync(() => isar.categorys.putSync(existing));

      await restore(
        backupOf(
          manga: [
            _manga('New', id: 50, categories: [3]),
          ],
          categories: [
            Category(id: 3, name: 'Reading', forItemType: ItemType.manga),
          ],
        ),
        merge: true,
        categoryDecisions: {'Reading': true},
      );

      final merged = isar.mangas.where().findAllSync().single;
      expect(merged.categories, [existing.id]);
    });

    test(
      'a new series binds to the installed source of its language',
      () async {
        // A multi-language extension: one source per language, one name.
        isar.writeTxnSync(
          () => isar.sources.putAllSync([
            Source(id: 1, name: 'Dex', lang: 'en', isAdded: true),
            Source(id: 2, name: 'Dex', lang: 'fr', isAdded: true),
          ]),
        );

        await restore(
          backupOf(
            manga: [
              _manga('Par id', id: 50, source: 'Dex', lang: 'fr', sourceId: 2),
              _manga(
                'Par langue',
                id: 51,
                source: 'Dex',
                lang: 'fr',
                sourceId: 99,
              ),
            ],
          ),
          merge: true,
        );

        final byName = {
          for (final m in isar.mangas.where().findAllSync()) m.name: m.sourceId,
        };
        expect(byName, {'Par id': 2, 'Par langue': 2});
      },
    );

    test('a series already in the library gets the chapters and history it '
        'lacks, as the preview counts them', () async {
      final local = _manga('Shared', sourceId: null);
      final read = Chapter(mangaId: null, name: 'One', url: '/1', isRead: true);
      isar.writeTxnSync(() {
        isar.mangas.putSync(local);
        read.mangaId = local.id;
        isar.chapters.putSync(read..manga.value = local);
        read.manga.saveSync();
        final history = History(
          itemType: ItemType.manga,
          chapterId: read.id,
          mangaId: local.id,
          date: '1000',
        )..chapter.value = read;
        isar.historys.putSync(history);
        history.chapter.saveSync();
      });

      final backup = backupOf(
        manga: [_manga('Shared', id: 50, sourceId: null)],
        chapters: [
          Chapter(id: 60, mangaId: 50, name: 'One', url: '/1'),
          Chapter(id: 61, mangaId: 50, name: 'Two', url: '/2', isRead: true),
          // No URL to tell it from the series' own: not counted, not added.
          Chapter(id: 62, mangaId: 50, name: 'Three', url: null),
        ],
        history: [
          History(
            itemType: ItemType.manga,
            chapterId: 61,
            mangaId: 50,
            date: '2000',
          ),
        ],
      );
      expect(previewMangayomiBackup(backup).newChapterCount, 1);

      await restore(backup, merge: true);

      final chapters = isar.chapters
          .where()
          .mangaIdEqualToAnyIsRead(local.id)
          .findAllSync();
      expect(chapters.map((c) => c.url), unorderedEquals(['/1', '/2']));
      // This device's own chapter keeps its read state.
      expect(chapters.firstWhere((c) => c.url == '/1').isRead, isTrue);
      final added = chapters.firstWhere((c) => c.url == '/2');
      expect(added.isRead, isTrue);
      // Still one history row, moved on to the chapter read later.
      final history = isar.historys.where().findAllSync().single;
      expect(history.chapterId, added.id);
      expect(history.date, '2000');
    });

    test('an older history in the backup leaves the series\' own', () async {
      final local = _manga('Shared', sourceId: null);
      final read = Chapter(mangaId: null, name: 'One', url: '/1');
      isar.writeTxnSync(() {
        isar.mangas.putSync(local);
        read.mangaId = local.id;
        isar.chapters.putSync(read..manga.value = local);
        read.manga.saveSync();
        final history = History(
          itemType: ItemType.manga,
          chapterId: read.id,
          mangaId: local.id,
          date: '3000',
        )..chapter.value = read;
        isar.historys.putSync(history);
        history.chapter.saveSync();
      });

      await restore(
        backupOf(
          manga: [_manga('Shared', id: 50, sourceId: null)],
          chapters: [Chapter(id: 61, mangaId: 50, name: 'Two', url: '/2')],
          history: [
            History(
              itemType: ItemType.manga,
              chapterId: 61,
              mangaId: 50,
              date: '2000',
            ),
          ],
        ),
        merge: true,
      );

      final history = isar.historys.where().findAllSync().single;
      expect(history.chapterId, read.id);
      expect(history.date, '3000');
    });
  });
}
