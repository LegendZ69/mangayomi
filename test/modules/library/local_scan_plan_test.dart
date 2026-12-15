import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/local_scan_plan.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/services/archive_reader/providers/archive_reader_providers.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:path/path.dart' as p;

import 'local_scan_fixture.dart';

void main() {
  setUpAll(initIsarCoreForTest);

  group('planLocalFolder', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('local-plan-'));
    tearDown(() => root.deleteSync(recursive: true));

    void file(String path, [List<int> bytes = const [0]]) =>
        File(p.join(root.path, path))
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes);

    Future<LocalFolderPlan> plan({
      bool Function(String virtualPath)? isKnownChapter,
    }) => planLocalFolder(
      LocalFolder(name: 'local', path: root.path),
      root,
      isKnownChapter: isKnownChapter,
    );

    LocalTitlePlan titled(LocalFolderPlan plan, String title) =>
        plan.titles.singleWhere((t) => t.title == title);

    test('the layouts that scanned before are planned as before', () async {
      file('Series/Chapter 1/1.jpg');
      file('Series/Chapter 2.cbz');
      file('Series/cover.jpg');
      file('Show/Episode 1.mkv');
      file('Show/Episode 1_subtitles/en.srt');
      file('Novel/Book.epub');

      final found = await plan();

      expect(found.skipped, isEmpty);
      expect(found.titles, hasLength(3));
      final series = titled(found, 'Series');
      expect(series.shape, LocalTitleShape.chapters);
      expect(series.itemType, ItemType.manga);
      expect(series.virtualPath, 'local/Series');
      expect(
        series.chaptersFor(ItemType.manga).map((c) => c.virtualPath).toSet(),
        {'local/Series/Chapter 1', 'local/Series/Chapter 2.cbz'},
      );
      expect(series.mangaChapters.map((c) => c.isDirectory).toSet(), {
        true,
        false,
      });
      // The cover and the metadata are looked for among these.
      expect(
        series.files.map((f) => p.basename(f.path)),
        contains('cover.jpg'),
      );

      final show = titled(found, 'Show');
      expect(show.itemType, ItemType.anime);
      expect(
        show.chaptersFor(ItemType.anime).single.virtualPath,
        'local/Show/Episode 1.mkv',
      );
      expect(show.chaptersFor(ItemType.manga), isEmpty);

      final novel = titled(found, 'Novel');
      expect(novel.itemType, ItemType.novel);
      expect(
        novel.chaptersFor(ItemType.novel).single.virtualPath,
        'local/Novel/Book.epub',
      );
    });

    test('a folder that holds its pages is a series with one chapter: '
        'itself', () async {
      file('Gallery/001.jpg');
      file('Gallery/002.jpg');

      final found = await plan();

      final gallery = found.titles.single;
      expect(gallery.title, 'Gallery');
      expect(gallery.shape, LocalTitleShape.looseGallery);
      expect(gallery.itemType, ItemType.manga);
      expect(gallery.virtualPath, 'local/Gallery');
      final chapter = gallery.chaptersFor(ItemType.manga).single;
      expect(chapter.virtualPath, 'local/Gallery');
      expect(chapter.isDirectory, isTrue);
      expect(p.equals(chapter.path, p.join(root.path, 'Gallery')), isTrue);
      expect(gallery.chaptersFor(ItemType.anime), isEmpty);
      expect(found.skipped, isEmpty);
    });

    test('bracketed and non-ASCII names are kept as they are', () async {
      const name = '[サークル (作者)] タイトル ～第2話～ (C99) [DL版]';
      file('$name/01.png');
      file('$name/02.png');
      file('[Circle] One shot (English) {v2}.cbz');

      final found = await plan();

      final gallery = titled(found, name);
      expect(gallery.virtualPath, 'local/$name');
      final single = titled(found, '[Circle] One shot (English) {v2}');
      expect(single.virtualPath, 'local/[Circle] One shot (English) {v2}.cbz');
    });

    test('artwork alone is not a gallery', () async {
      file('Anime/poster.jpg');
      file('Anime/fanart.jpg');
      file('Single/001.jpg');

      final found = await plan();

      expect(found.titles, isEmpty);
      expect(
        {for (final skip in found.skipped) skip.name: skip.reason},
        {
          'Anime': LocalScanSkipReason.tooFewImages,
          'Single': LocalScanSkipReason.tooFewImages,
        },
      );
    });

    test('a series laid out one folder too deep is not a gallery of its '
        'artwork', () async {
      file('Show/poster.jpg');
      file('Show/banner.jpg');
      file('Show/still.jpg');
      file('Show/Season 1/e1.mkv');

      final found = await plan();

      expect(found.titles, isEmpty);
      expect(found.skipped.single.name, 'Show');
      expect(found.skipped.single.reason, LocalScanSkipReason.nestedTooDeep);
    });

    test('a file lying directly in the local folder is a series of its '
        'own', () async {
      file('One.cbz');
      file('Film.mkv');
      file('Book.epub');

      final found = await plan();

      final one = titled(found, 'One');
      expect(one.shape, LocalTitleShape.singleFile);
      expect(one.itemType, ItemType.manga);
      expect(one.virtualPath, 'local/One.cbz');
      final chapter = one.chaptersFor(ItemType.manga).single;
      expect(chapter.virtualPath, 'local/One.cbz');
      expect(chapter.isDirectory, isFalse);
      expect(one.files, isEmpty);

      final film = titled(found, 'Film');
      expect(film.itemType, ItemType.anime);
      expect(
        film.chaptersFor(ItemType.anime).single.virtualPath,
        'local/Film.mkv',
      );
      final book = titled(found, 'Book');
      expect(book.itemType, ItemType.novel);
      expect(
        book.chaptersFor(ItemType.novel).single.virtualPath,
        'local/Book.epub',
      );
    });

    test('beside a folder of its name, a file keeps its extension as its '
        'title', () async {
      file('One/Chapter 1/1.jpg');
      file('One.cbz');
      file('Two.cbz');
      file('Two.zip');

      final found = await plan();

      // Browse opens a local entry by name: each needs its own.
      expect(found.titles.map((t) => t.title).toSet(), {
        'One',
        'One.cbz',
        'Two',
        'Two.zip',
      });
      expect(titled(found, 'One').shape, LocalTitleShape.chapters);
      expect(titled(found, 'One.cbz').virtualPath, 'local/One.cbz');
      expect(titled(found, 'Two').virtualPath, 'local/Two.cbz');
    });

    test('hidden files, hidden folders and other files are passed over '
        'without a word', () async {
      file('.DS_Store');
      file('notes.txt');
      file('.hidden.cbz');
      file('.thumbnails/1.jpg');
      file('.thumbnails/2.jpg');
      // Where the player puts the subtitles it downloads for a lone video.
      file('Film_subtitles/en.srt');

      final found = await plan();

      expect(found.titles, isEmpty);
      expect(found.skipped, isEmpty);
      expect(found.entryNames, {
        '.DS_Store',
        'notes.txt',
        '.hidden.cbz',
        '.thumbnails',
        'Film_subtitles',
      });
    });

    test('what was left out says why', () async {
      Directory(p.join(root.path, 'Empty')).createSync();
      file('Deep/Volume 1/Chapter 1/1.jpg');
      file('Papers/a.pdf');
      file('Papers/b.PDF');
      file('Papers/c.txt');
      file('Papers/.DS_Store');

      final found = await plan();

      expect(found.titles, isEmpty);
      final byName = {for (final skip in found.skipped) skip.name: skip};
      expect(byName['Empty']!.reason, LocalScanSkipReason.emptyFolder);
      expect(byName['Deep']!.reason, LocalScanSkipReason.nestedTooDeep);
      expect(byName['Papers']!.reason, LocalScanSkipReason.noSupportedContent);
      expect(byName['Papers']!.detail, '.pdf, .txt');
    });

    test('a chapter folder already imported is not listed again', () async {
      // Empty on disk: only its being known makes it a chapter.
      Directory(p.join(root.path, 'Series', 'Chapter 1'))
          .createSync(recursive: true);

      expect((await plan()).titles, isEmpty);
      final found = await plan(
        isKnownChapter: (path) => path == 'local/Series/Chapter 1',
      );
      expect(
        found.titles.single.mangaChapters.single.virtualPath,
        'local/Series/Chapter 1',
      );
    });

    test('the first page is the one the reader opens on', () async {
      file('Gallery/10.jpg');
      file('Gallery/2.jpg');
      file('Gallery/notes.txt');

      final gallery = (await plan()).titles.single;
      expect(p.basename(firstPageImage(gallery.files)!.path), '2.jpg');
      expect(
        p.basename((await firstLocalImageFile(Directory(gallery.path)))!.path),
        '2.jpg',
      );
    });
  });

  group('scanning one-shots', () {
    testWidgets('a gallery and a lone archive become one series with one '
        'chapter each, once', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        final second = [...png, 2];
        final tenth = [...png, 10];
        await scan.file('Gallery/10.png', tenth);
        await scan.file('Gallery/2.png', second);
        await scan.file('One.cbz', cbz(['001.png', '002.png']));
        await scan.file('Series/Chapter 1/001.png', png);

        final first = await scan.run();

        expect(first.addedMangaIds, hasLength(3));
        expect(first.addedChapters, 3);
        expect(first.seriesSeen, 3);
        expect(first.skipped, isEmpty);
        final gallery = scan.manga('local/Gallery');
        expect(gallery.name, 'Gallery');
        expect(gallery.itemType, ItemType.manga);
        expect(gallery.favorite, isFalse);
        // The first page in the reader's order, not the first by name.
        expect(gallery.customCoverImage, second);
        expect(scan.chapters('local/Gallery').single.name, 'Gallery');
        expect(scan.chapterPaths('local/Gallery'), ['local/Gallery']);
        final one = scan.manga('local/One.cbz');
        expect(one.name, 'One');
        expect(one.customCoverImage, png);
        expect(scan.chapters('local/One.cbz').single.name, 'One');
        expect(scan.chapterPaths('local/One.cbz'), ['local/One.cbz']);
        // The layout that scanned before still does.
        expect(scan.chapterPaths('local/Series'), ['local/Series/Chapter 1']);

        // The chapter opens: its path is the folder, read in page order.
        final resolved = await resolveLocalArchivePath(
          scan.chapters('local/Gallery').single.archivePath!,
        );
        expect(Directory(resolved).existsSync(), isTrue);
        final pages = await scan.container.read(
          getArchiveDataFromFileProvider(resolved).future,
        );
        expect(pages.images!.map((image) => image.name), ['2.png', '10.png']);

        final again = await scan.run();

        expect(again.addedMangaIds, isEmpty);
        expect(again.addedChapters, 0);
        expect(again.seriesSeen, 3);
        expect(scan.mangas, hasLength(3));
        expect(scan.chapterPaths('local/Gallery'), ['local/Gallery']);
        expect(scan.chapterPaths('local/One.cbz'), ['local/One.cbz']);
      });
      await clearToasts(tester);
    });

    testWidgets('an archive that does not open is left out and said so, '
        'until it is whole', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await scan.file('Backup.zip', [0, 1, 2]);

        final first = await scan.run();

        expect(scan.mangas, isEmpty);
        expect(first.skipped.single.name, 'Backup.zip');
        expect(first.skipped.single.reason, LocalScanSkipReason.unreadable);
        // Skipped, so not also counted as a series seen.
        expect(first.seriesSeen, 0);
        // Said again by the next scan, without the file being opened again.
        expect((await scan.run()).skipped.single.name, 'Backup.zip');

        await scan.file('Backup.zip', cbz(['001.png']));
        final whole = await scan.run();

        expect(whole.skipped, isEmpty);
        expect(scan.manga('local/Backup.zip').name, 'Backup');
      });
      await clearToasts(tester);
    });
  });

  group('deleting a one-shot from the device', () {
    testWidgets('a gallery loses its pages and nothing else', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await scan.file('Gallery/001.png', png);
        await scan.file('Gallery/002.png', png);
        final notes = await scan.file('Gallery/notes.txt', [1]);
        final extra = await scan.file('Gallery/extras/readme.txt', [1]);
        final other = await scan.file('Other/001.png', png);
        await scan.file('Other/002.png', png);
        await scan.run();

        final folder = await deleteImport(scan.manga('local/Gallery'), '');

        // The folder to drop once empty is the gallery, not the one above.
        expect(p.equals(folder, p.join(scan.localPath, 'Gallery')), isTrue);
        expect(Directory(folder).listSync().map((e) => p.basename(e.path)), {
          'notes.txt',
          'extras',
        });
        expect(notes.existsSync(), isTrue);
        expect(extra.existsSync(), isTrue);
        expect(other.existsSync(), isTrue);
      });
      await clearToasts(tester);
    });

    testWidgets('a lone file goes, the local folder it lay in stays', (
      tester,
    ) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        final one = await scan.file('One.cbz', cbz(['001.png']));
        await scan.run();

        final folder = await deleteImport(scan.manga('local/One.cbz'), '');

        expect(one.existsSync(), isFalse);
        // Empty now, and still not the caller's to remove.
        expect(folder, isEmpty);
        expect(Directory(scan.localPath).existsSync(), isTrue);
      });
      await clearToasts(tester);
    });

    testWidgets('a series of chapters is deleted as before', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await scan.file('Series/Chapter 1/001.png', png);
        await scan.file('Series/Chapter 2.cbz', cbz(['001.png']));
        await scan.run();

        final folder = await deleteImport(scan.manga('local/Series'), '');

        expect(p.equals(folder, p.join(scan.localPath, 'Series')), isTrue);
        expect(Directory(folder).listSync(), isEmpty);
      });
      await clearToasts(tester);
    });

    test('a configured local folder is told from a folder inside it', () {
      final folders = [
        LocalFolder(name: 'local', path: p.join('data', 'Mangayomi', 'local')),
        LocalFolder(name: 'Shelf', path: p.join('mnt', 'shelf')),
      ];
      expect(isLocalFolderRoot(p.join('mnt', 'shelf'), folders), isTrue);
      expect(isLocalFolderRoot(p.join('mnt', 'shelf', ''), folders), isTrue);
      expect(
        isLocalFolderRoot(p.join('mnt', 'shelf', 'Series'), folders),
        isFalse,
      );
      expect(isLocalFolderRoot('', folders), isFalse);
    });
  });
}
