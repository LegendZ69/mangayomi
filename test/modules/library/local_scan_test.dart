// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/library/providers/file_scanner.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

// A 16x16 PNG, and the same one told apart by a trailing byte.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAI0lEQVR4nGP8//8/AymAiSTVDKMaiANMRKqDg1ENxACSQwkAVW0DHeN02ZEAAAAASUVORK5CYII=',
);
final _otherPng = [..._png, 0];

Manga _manga({
  String? name = 'Title',
  ItemType itemType = ItemType.manga,
  String link = 'local/Title',
}) => Manga(
  source: 'local',
  author: '',
  artist: '',
  genre: [],
  imageUrl: '',
  lang: '',
  link: link,
  name: name,
  status: Status.unknown,
  description: '',
  isLocalArchive: true,
  itemType: itemType,
  sourceId: null,
);

void main() {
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

  group('classifyLocalTitle', () {
    ItemType? classify({
      int imageDirs = 0,
      int archives = 0,
      int videos = 0,
      int epubs = 0,
    }) => classifyLocalTitle(
      imageDirs: imageDirs,
      archives: archives,
      videos: videos,
      epubs: epubs,
    );

    test('an anime folder stays anime beside an archive or a folder of '
        'images', () {
      expect(classify(videos: 12, archives: 1), ItemType.anime);
      expect(classify(videos: 12, imageDirs: 1), ItemType.anime);
      expect(classify(videos: 1, archives: 1), ItemType.anime);
    });

    test('a manga folder stays manga beside a stray video', () {
      expect(classify(archives: 10, videos: 1), ItemType.manga);
      expect(classify(imageDirs: 3, archives: 2, videos: 4), ItemType.manga);
    });

    test('what a folder holds alone decides as before', () {
      expect(classify(imageDirs: 1), ItemType.manga);
      expect(classify(archives: 1), ItemType.manga);
      expect(classify(videos: 1), ItemType.anime);
      expect(classify(epubs: 1), ItemType.novel);
      expect(classify(epubs: 3, archives: 1), ItemType.manga);
      expect(classify(), isNull);
    });
  });

  group('applyLocalMetadata', () {
    test('the details.json of another app leaves the title its name', () {
      final manga = _manga(name: 'Foo');
      final changed = applyLocalMetadata(manga, {
        'title': 'Foo',
        'author': 'X',
        'status': '1',
      });
      expect(changed, true);
      expect(manga.name, 'Foo');
      expect(manga.author, 'X');
      expect(manga.genre, isEmpty);
      expect(manga.status, Status.unknown);
    });

    test('a JSON that is not metadata changes nothing', () {
      final manga = _manga(name: 'Foo');
      expect(
        applyLocalMetadata(manga, {
          'metadata': {'name': 'Nested'},
        }),
        false,
      );
      expect(applyLocalMetadata(manga, ['Foo']), false);
      expect(applyLocalMetadata(manga, null), false);
      expect(manga.name, 'Foo');
      expect(manga.genre, isEmpty);
    });

    test('a value of another type is left out, the others applied', () {
      final manga = _manga(name: 'Foo')..genre = ['Drama'];
      final changed = applyLocalMetadata(manga, {
        'name': 7,
        'artist': ['A', 'B'],
        'genre': 'Action',
        'status': 99,
        'description': 'About Foo',
      });
      expect(changed, true);
      expect(manga.name, 'Foo');
      expect(manga.artist, '');
      expect(manga.genre, ['Drama']);
      expect(manga.status, Status.unknown);
      expect(manga.description, 'About Foo');
    });

    test('Mangayomi metadata.json is applied, once', () {
      final manga = _manga(name: 'Folder');
      final metadata = {
        'name': 'Foo',
        'description': 'About Foo',
        'artist': 'A',
        'author': 'B',
        'genre': ['Action', 3, 'Drama'],
        'status': Status.completed.index,
        'imageUrl': '',
      };
      expect(applyLocalMetadata(manga, metadata), true);
      expect(manga.name, 'Foo');
      expect(manga.description, 'About Foo');
      expect(manga.artist, 'A');
      expect(manga.author, 'B');
      expect(manga.genre, ['Action', 'Drama']);
      expect(manga.status, Status.completed);
      // Nothing left to change: the scan must not mark the title as updated.
      expect(applyLocalMetadata(manga, metadata), false);
    });
  });

  test('a folder already imported as a chapter is not listed again', () async {
    final listed = <String>[];
    final dirs = await localImageChapterDirs(
      [
        Directory('/local/Title/Chapter 1'),
        Directory('/local/Title/Chapter 2'),
        Directory('/local/Title/Empty'),
        Directory('/local/Title/Episode 1_subtitles'),
        Directory('/local/Title/.thumbnails'),
      ],
      isKnownChapter: (dir) => p.basename(dir.path) == 'Chapter 1',
      holdsImages: (dir) async {
        listed.add(p.basename(dir.path));
        return p.basename(dir.path) == 'Chapter 2';
      },
    );
    expect(dirs.map((dir) => p.basename(dir.path)), ['Chapter 1', 'Chapter 2']);
    expect(listed, ['Chapter 2', 'Empty']);
  });

  group('scanLocalLibrary', () {
    testWidgets('a JSON without a name leaves the title its folder name, and '
        'the next scan leaves the title alone', (tester) async {
      await _pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await _ScanFixture.open();
        await scan.file('Foo/Chapter 1/001.png', _png);
        await scan.file(
          'Foo/details.json',
          utf8.encode('{"title":"Foo","author":"X","status":"1"}'),
        );
        // An entry saved without its name by an earlier version.
        await scan.file('Bar/Chapter 1/001.png', _png);
        isar.writeTxnSync(
          () => isar.mangas.putSync(
            _manga(name: null, link: 'local/Bar')..genre = null,
          ),
        );

        await scan.run();

        final foo = scan.manga('local/Foo');
        expect(foo.name, 'Foo');
        expect(foo.author, 'X');
        expect(foo.genre, isEmpty);
        expect(foo.status, Status.unknown);
        final bar = scan.manga('local/Bar');
        expect(bar.name, 'Bar');
        expect(bar.genre, isEmpty);

        // Nothing changed on disk: no title is written again.
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await scan.run();
        expect(scan.manga('local/Foo').lastUpdate, foo.lastUpdate);
        expect(scan.manga('local/Bar').lastUpdate, bar.lastUpdate);
      });
      await _clearToasts(tester);
    });

    testWidgets('an epub that cannot be read does not stop the scan', (
      tester,
    ) async {
      await _pumpToastHost(tester);
      await tester.runAsync(() async {
        final shelf = await Directory.systemTemp.createTemp('local-shelf-');
        addTearDown(() => shelf.delete(recursive: true));
        final scan = await _ScanFixture.open(
          folders: [LocalFolder(name: 'Shelf', path: shelf.path)],
        );
        // Not an epub at all. (Under test the Rust parser is not loaded
        // either: any epub fails here, which is the case being tested.)
        await scan.file('Novel/Vol 3.epub', utf8.encode('half copied'));
        await scan.file('Comic/Chapter 1/001.png', _png);
        await scan.file('Episode 1.mp4', [0], root: p.join(shelf.path, 'Show'));

        await scan.run();

        expect(scan.chapterPaths('local/Novel'), isEmpty);
        expect(scan.chapterPaths('local/Comic'), ['local/Comic/Chapter 1']);
        // The folders after the one with the bad file are scanned too.
        expect(scan.chapterPaths('Shelf/Show'), ['Shelf/Show/Episode 1.mp4']);
      });
      await _clearToasts(tester);
    });

    testWidgets('a scan keeps the covers it finds no file for and writes back '
        'only the titles it changed', (tester) async {
      await _pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await _ScanFixture.open();
        await scan.file('Novel/Book.epub', [0]);
        await scan.file('Show/Episode 1.mp4', [0]);
        await scan.file('Show/Episode 2.mp4', [0]);
        late Manga novel;
        late Manga show;
        isar.writeTxnSync(() {
          // A cover taken from the epub, and one chosen in the app.
          novel = _manga(
            name: 'Novel',
            itemType: ItemType.novel,
            link: 'local/Novel',
          )..customCoverImage = [1, 2, 3];
          show = _manga(
            name: 'Show',
            itemType: ItemType.anime,
            link: 'local/Show',
          )..customCoverImage = [9, 9];
          isar.mangas.putAllSync([novel, show]);
          isar.chapters.putAllSync([
            Chapter(
              mangaId: novel.id,
              name: 'Book',
              archivePath: 'local/Novel/Book.epub',
            ),
            Chapter(
              mangaId: show.id,
              name: 'Episode 1',
              archivePath: 'local/Show/Episode 1.mp4',
            ),
          ]);
        });
        var novelWrites = 0;
        final showWritten = Completer<void>();
        final subscriptions = [
          isar.mangas.watchObjectLazy(novel.id!).listen((_) => novelWrites++),
          isar.mangas.watchObjectLazy(show.id!).listen((_) {
            if (!showWritten.isCompleted) showWritten.complete();
          }),
        ];
        addTearDown(() async {
          for (final subscription in subscriptions) {
            await subscription.cancel();
          }
        });

        // Only the show gets something new: its second episode.
        await scan.run();
        await showWritten.future.timeout(const Duration(seconds: 10));
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(scan.chapterPaths('local/Show'), [
          'local/Show/Episode 1.mp4',
          'local/Show/Episode 2.mp4',
        ]);
        expect(scan.manga('local/Show').customCoverImage, [9, 9]);
        expect(scan.manga('local/Novel').customCoverImage, [1, 2, 3]);
        // The novel did not change: writing it back from the copy read when
        // the scan started would undo what changed in it meanwhile.
        expect(novelWrites, 0);
      });
      await _clearToasts(tester);
    });

    testWidgets('only what the entry can open becomes a chapter', (
      tester,
    ) async {
      await _pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await _ScanFixture.open();
        for (var i = 1; i <= 3; i++) {
          await scan.file('Show/Episode $i.mkv', [0]);
        }
        await scan.file('Show/Fonts.zip', [0]);
        await scan.file('Show/Scans/001.png', _png);

        await scan.run();

        expect(scan.manga('local/Show').itemType, ItemType.anime);
        expect(scan.chapterPaths('local/Show'), [
          'local/Show/Episode 1.mkv',
          'local/Show/Episode 2.mkv',
          'local/Show/Episode 3.mkv',
        ]);
      });
      await _clearToasts(tester);
    });

    testWidgets('a cover is imported, then read again only when replaced', (
      tester,
    ) async {
      await _pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await _ScanFixture.open();
        await scan.file('Show/Episode 1.mp4', [0]);
        await scan.file('Show/cover.png', _png);

        await scan.run();
        final imported = scan.manga('local/Show');
        expect(imported.customCoverImage, _png);

        await Future<void>.delayed(const Duration(milliseconds: 5));
        await scan.run();
        expect(scan.manga('local/Show').lastUpdate, imported.lastUpdate);

        await scan.file('Show/cover.png', _otherPng);
        await scan.run();
        expect(scan.manga('local/Show').customCoverImage, _otherPng);
      });
      await _clearToasts(tester);
    });

    testWidgets('a cover too large to store is reported once, not on every '
        'scan', (tester) async {
      await _pumpToastHost(tester);
      final tooLarge = find.textContaining('larger than 5MB');
      late _ScanFixture scan;
      await tester.runAsync(() async {
        scan = await _ScanFixture.open();
        await scan.file('Show/Episode 1.mp4', [0]);
        await scan.file('Show/cover.png', List.filled(5 * 1024 * 1024 + 1, 0));
        await scan.run();
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tooLarge, findsOneWidget);
      await _clearToasts(tester);
      expect(tooLarge, findsNothing);

      await tester.runAsync(scan.run);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tooLarge, findsNothing);
      expect(scan.manga('local/Show').customCoverImage, isNull);
      await _clearToasts(tester);
    });
  });
}

Future<void> _pumpToastHost(WidgetTester tester) => tester.pumpWidget(
  MaterialApp(
    builder: BotToastInit(),
    home: const Scaffold(body: SizedBox.expand()),
  ),
);

Future<void> _clearToasts(WidgetTester tester) async {
  BotToast.cleanAll();
  await tester.pumpAndSettle();
}

/// A temporary documents directory holding the default `local` folder, and
/// the database a scan of it writes to.
class _ScanFixture {
  _ScanFixture._(this.localPath, this._container);

  final String localPath;
  final ProviderContainer _container;

  static Future<_ScanFixture> open({
    List<LocalFolder> folders = const [],
  }) async {
    final directory = await Directory.systemTemp.createTemp('local-scan-');
    addTearDown(() => directory.delete(recursive: true));
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    addTearDown(() => PathProviderPlatform.instance = previousPaths);
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        SettingsSchema,
        SourceSchema,
        HistorySchema,
        UpdateSchema,
        DownloadSchema,
        SyncPreferenceSchema,
        ChangedPartSchema,
      ],
      directory: directory.path,
      name: 'local_scan_${directory.path.hashCode}',
    );
    // Registered after the directory's: run first, so the files are closed
    // when the directory goes. Queued writes are let through before.
    addTearDown(() async {
      await dbWriteQueue.run(() {});
      await isar.close(deleteFromDisk: true);
    });
    isar.writeTxnSync(
      () => isar.settings.putSync(Settings()..namedLocalFolders = folders),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final localPath = p.join(directory.path, 'Mangayomi', 'local');
    await Directory(localPath).create(recursive: true);
    return _ScanFixture._(localPath, container);
  }

  /// Writes [bytes] to [path], relative to the `local` folder or to [root].
  Future<void> file(String path, List<int> bytes, {String? root}) async {
    final file = File(p.join(root ?? localPath, path));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  /// Scans again. Invalidated first: a scan that has ended is only disposed
  /// of a moment later, and until then reading it hands back the ended one.
  Future<void> run() {
    _container.invalidate(scanLocalLibraryProvider);
    return _container.read(scanLocalLibraryProvider.future);
  }

  Manga manga(String link) =>
      isar.mangas.filter().linkEqualTo(link).findFirstSync()!;

  List<String?> chapterPaths(String mangaLink) =>
      isar.chapters
          .filter()
          .mangaIdEqualTo(manga(mangaLink).id)
          .findAllSync()
          .map((chapter) => chapter.archivePath)
          .toList()
        ..sort();
}
