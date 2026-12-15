import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/download_index.dart';
import 'package:path/path.dart' as p;

void main() {
  group('findDiskCopy', () {
    late Directory series;

    setUp(() => series = Directory.systemTemp.createTempSync('download-index'));
    tearDown(() => series.deleteSync(recursive: true));

    void write(String path) {
      final file = File(p.join(series.path, path));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('x');
    }

    Future<DiskCopy> find(String name, {String? folderName}) =>
        findDiskCopy(series, name: name, folderName: folderName ?? name);

    test('finds an archive under the raw and the sanitised name', () async {
      write('Chapter 1.cbz');
      expect(await find('Chapter 1'), DiskCopy.archive);
      // The downloader replaces forbidden characters with spaces.
      write('Chapter 2  Beginnings.cbz');
      expect(await find('Chapter 2: Beginnings'), DiskCopy.archive);
    });

    test('finds an episode\'s video', () async {
      write('Episode 1  Pilot.mp4');
      expect(await find('Episode 1: Pilot'), DiskCopy.video);
    });

    test('finds a novel chapter\'s page inside its folder', () async {
      write(p.join('Chapter 3', 'Chapter 3.html'));
      expect(await find('Chapter 3'), DiskCopy.folderHtml);
    });

    test('finds a folder of pages', () async {
      write(p.join('Chapter 4', '001.webp'));
      expect(await find('Chapter 4'), DiskCopy.pages);
    });

    test('finds nothing in an empty folder or another chapter\'s', () async {
      Directory(p.join(series.path, 'Chapter 5')).createSync();
      write('Chapter 6.cbz');
      expect(await find('Chapter 5'), DiskCopy.none);
    });

    test('finds nothing in a series directory that is not there', () async {
      expect(
        await findDiskCopy(
          Directory(p.join(series.path, 'missing')),
          name: 'Chapter 1',
          folderName: 'Chapter 1',
        ),
        DiskCopy.none,
      );
    });

    test('a name leading out of the series does not find another', () async {
      write('Other.cbz');
      final inner = Directory(p.join(series.path, 'inner'))..createSync();
      expect(
        await findDiskCopy(inner, name: '../Other', folderName: 'x'),
        DiskCopy.none,
      );
    });
  });

  group('canRestoreMark', () {
    test('takes what is complete by construction', () {
      expect(canRestoreMark(DiskCopy.archive, ItemType.manga), isTrue);
      expect(canRestoreMark(DiskCopy.video, ItemType.anime), isTrue);
      expect(canRestoreMark(DiskCopy.folderHtml, ItemType.novel), isTrue);
    });

    test('never a folder of pages, which may be half downloaded', () {
      expect(canRestoreMark(DiskCopy.pages, ItemType.manga), isFalse);
      expect(canRestoreMark(DiskCopy.none, ItemType.manga), isFalse);
      expect(canRestoreMark(DiskCopy.looseHtml, ItemType.novel), isFalse);
    });
  });

  group('checkDownloadIndex', () {
    late Directory dir;
    late Directory seriesDirectory;
    late Isar db;

    setUpAll(() async {
      await Isar.initializeIsarCore(download: true);
    });

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mangayomi-download-index-');
      seriesDirectory = Directory(p.join(dir.path, 'downloads', 'Series'))
        ..createSync(recursive: true);
      db = await StorageProvider().initDB(dir.path);
      app.isar = db;
    });

    tearDown(() async {
      await db.close(deleteFromDisk: true);
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    /// A library series of [chapters] chapters; those in [marked] carry a
    /// finished download record, those in [queued] a queued one.
    Future<List<Chapter>> series({
      required int chapters,
      Set<int> marked = const {},
      Set<int> queued = const {},
    }) async {
      final manga = Manga(
        source: 'Demo',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: null,
        lang: 'en',
        link: '/series',
        name: 'Series',
        status: Status.ongoing,
        description: '',
        sourceId: null,
        favorite: true,
      );
      final made = <Chapter>[];
      await db.writeTxn(() async {
        await db.mangas.put(manga);
        for (var i = 1; i <= chapters; i++) {
          final chapter = Chapter(mangaId: manga.id, name: 'Chapter $i');
          await db.chapters.put(chapter);
          chapter.manga.value = manga;
          await chapter.manga.save();
          made.add(chapter);
          if (marked.contains(i) || queued.contains(i)) {
            final download = Download(
              id: chapter.id,
              succeeded: 100,
              failed: 0,
              total: 100,
              isDownload: marked.contains(i),
              isStartDownload: queued.contains(i),
            );
            await db.downloads.put(download);
            download.chapter.value = chapter;
            await download.chapter.save();
          }
        }
      });
      return made;
    }

    void archive(String name) =>
        File(p.join(seriesDirectory.path, '$name.cbz')).writeAsStringSync('x');

    Future<DownloadIndexDiff> check({bool reachable = true}) =>
        checkDownloadIndex(
          directoriesOf: (_) async => [seriesDirectory],
          rootReachable: () async => reachable,
        );

    test('finds the one mark whose file was deleted', () async {
      final chapters = await series(chapters: 3, marked: {1, 2, 3});
      archive('Chapter 1');
      archive('Chapter 3');

      final diff = await check();
      expect(diff.unreachable, isFalse);
      expect(diff.checked, 3);
      expect(diff.staleIds, [chapters[1].id]);
      expect(diff.restorable, isEmpty);

      await applyDownloadIndexDiff(diff);
      expect(await db.downloads.get(chapters[1].id!), isNull);
      expect((await db.downloads.get(chapters[0].id!))?.isDownload, isTrue);
      expect((await db.downloads.get(chapters[2].id!))?.isDownload, isTrue);
    });

    test('marks an archive found with no record', () async {
      final chapters = await series(chapters: 2);
      archive('Chapter 2');

      final diff = await check();
      expect(diff.staleIds, isEmpty);
      expect(diff.restorable.map((c) => c.id), [chapters[1].id]);

      await applyDownloadIndexDiff(diff);
      final download = await db.downloads.get(chapters[1].id!);
      expect(download?.isDownload, isTrue);
      expect(download?.isStartDownload, isFalse);
      await download!.chapter.load();
      expect(download.chapter.value?.id, chapters[1].id);
      expect(await db.downloads.get(chapters[0].id!), isNull);
    });

    test('does not mark a folder of pages it cannot tell complete', () async {
      await series(chapters: 1);
      final folder = Directory(p.join(seriesDirectory.path, 'Chapter 1'))
        ..createSync();
      File(p.join(folder.path, '001.jpg')).writeAsStringSync('x');

      expect((await check()).isClean, isTrue);
    });

    test('marks only from the downloads folder, not a local folder', () async {
      final chapters = await series(chapters: 2, marked: {1});
      // A local folder, which older builds downloaded to and which also
      // holds the user's own comics.
      final local = Directory(p.join(dir.path, 'local', 'Series'))
        ..createSync(recursive: true);
      for (final name in ['Chapter 1', 'Chapter 2']) {
        File(p.join(local.path, '$name.cbz')).writeAsStringSync('x');
      }

      final diff = await checkDownloadIndex(
        directoriesOf: (_) async => [seriesDirectory, local],
        rootReachable: () async => true,
      );
      // The marked chapter found there keeps its mark; the other one is not
      // marked from a file that may be the user's own.
      expect(diff.isClean, isTrue);
      expect(diff.checked, 1);
      expect(await db.downloads.get(chapters[1].id!), isNull);
    });

    test('leaves a queued download alone', () async {
      final chapters = await series(chapters: 2, queued: {1});
      archive('Chapter 1');

      final diff = await check();
      expect(diff.isClean, isTrue);
      expect(diff.checked, 0);
      final download = await db.downloads.get(chapters[0].id!);
      expect(download?.isStartDownload, isTrue);
      expect(download?.isDownload, isFalse);
    });

    test('a series folder deleted whole leaves every mark stale', () async {
      final chapters = await series(chapters: 2, marked: {1, 2});
      seriesDirectory.deleteSync(recursive: true);

      final diff = await check();
      expect(diff.staleIds, unorderedEquals([chapters[0].id, chapters[1].id]));
    });

    test('an unreachable folder changes nothing', () async {
      final chapters = await series(chapters: 2, marked: {1, 2});

      final diff = await check(reachable: false);
      expect(diff.unreachable, isTrue);
      expect(diff.isClean, isTrue);

      await applyDownloadIndexDiff(diff);
      expect(await db.downloads.count(), 2);
      expect((await db.downloads.get(chapters[0].id!))?.isDownload, isTrue);
    });

    test('a download started since the check keeps its record', () async {
      final chapters = await series(chapters: 1, marked: {1});
      final diff = await check();
      expect(diff.staleIds, [chapters[0].id]);

      // Deleted and queued again while the confirmation was open.
      await db.writeTxn(() async {
        final download = (await db.downloads.get(chapters[0].id!))!
          ..isDownload = false
          ..isStartDownload = true;
        await db.downloads.put(download);
      });
      await applyDownloadIndexDiff(diff);
      expect(await db.downloads.get(chapters[0].id!), isNotNull);
    });
  });
}
