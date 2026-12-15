// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/manga/detail/providers/export_metadata.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// Names a site can send that are no folder of their own: joined to the
/// series folder they are that folder, or the one above it.
const _noFolder = ['', '   ', '.', '..', '...', ' . '];

Manga _manga(
  String name, {
  String source = 'Source',
  ItemType itemType = ItemType.manga,
}) => Manga(
  id: 1,
  source: source,
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: '',
  name: name,
  status: Status.ongoing,
  description: '',
  sourceId: 1,
  itemType: itemType,
);

Chapter _chapter(String name, {int id = 1, String scanlator = ''}) =>
    Chapter(id: id, mangaId: 1, name: name, scanlator: scanlator);

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('storage_folders');
    PathProviderPlatform.instance = _Paths(directory.path);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('asFolderName only replaces a name that is no folder of its own', () {
    for (final name in _noFolder) {
      expect(name.asFolderName, '_', reason: '"$name"');
    }
    for (final name in ['Chapter 1', '.hidden', 'Vol. 1.', 'a..b', '_']) {
      expect(name.asFolderName, name);
    }
  });

  group('getMangaChapterDirectory', () {
    final series = Directory(p.join('downloads', 'Manga', 'Source', 'Series'));

    test(
      'is inside the series folder whatever the chapter is called',
      () async {
        for (final name in _noFolder) {
          final result = await StorageProvider().getMangaChapterDirectory(
            _chapter(name),
            mangaMainDirectory: series,
          );
          expect(
            p.isWithin(series.path, result!.path),
            isTrue,
            reason: '"$name" gave ${result.path}',
          );
        }
      },
    );

    test('leaves the folder of every other chapter where it was', () async {
      Future<String> folder(String name, {String scanlator = ''}) async =>
          p.basename(
            (await StorageProvider().getMangaChapterDirectory(
              _chapter(name, scanlator: scanlator),
              mangaMainDirectory: series,
            ))!.path,
          );

      expect(await folder('Chapter 1'), 'Chapter 1');
      expect(await folder(' Chapter 1: Start '), 'Chapter 1_ Start');
      expect(await folder('Chapter 1', scanlator: 'Team'), 'Team_Chapter 1');
      expect(await folder('..', scanlator: 'Team'), 'Team_..');
    });
  });

  group('getMangaMainDirectory', () {
    Future<String> seriesFolder(Manga manga) async {
      final chapter = _chapter('Chapter 1')..manga.value = manga;
      return (await StorageProvider().getMangaMainDirectory(
        chapter,
        settings: Settings(),
      ))!.path;
    }

    late String typeFolder;
    setUp(() async {
      typeFolder = p.dirname(p.dirname(await seriesFolder(_manga('Series'))));
      expect(p.basename(typeFolder), 'Manga');
    });

    test('is inside the source folder whatever the series is called', () async {
      final sourceFolder = p.join(typeFolder, 'Source (EN)');
      for (final name in _noFolder) {
        final result = await seriesFolder(_manga(name));
        expect(
          p.isWithin(sourceFolder, result),
          isTrue,
          reason: '"$name" gave $result',
        );
      }
    });

    test('a source name cannot lead out of the downloads folder', () async {
      for (final source in ['../../../Elsewhere', '/Elsewhere', 'a/../../b']) {
        final result = await seriesFolder(_manga('Series', source: source));
        expect(
          p.isWithin(typeFolder, result),
          isTrue,
          reason: '"$source" gave $result',
        );
      }
    });

    test('every other source and series keeps its folder', () async {
      expect(
        await seriesFolder(_manga('Series: Two', source: 'Site: A/B')),
        p.join(typeFolder, 'Site: A/B (EN)', 'Series_ Two'),
      );
    });
  });

  group('deleteDownloadedFiles', () {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      // The binding answers every request with a 400, and the core's own
      // download is the one request that has to be real.
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = overrides;
      }
    });

    late Directory series;
    late Directory other;

    setUp(() async {
      isar = await Isar.open(
        [
          MangaSchema,
          ChapterSchema,
          DownloadSchema,
          SettingsSchema,
          SourceSchema,
        ],
        directory: directory.path,
        name: 'folders_${directory.path.hashCode}',
      );
      isar.writeTxnSync(() => isar.settings.putSync(Settings()));
      final chapter = _chapter('Chapter 1')..manga.value = _manga('Series');
      series = (await StorageProvider().getMangaMainDirectory(chapter))!;
      // What must survive the deletion of another chapter: a downloaded
      // chapter of this series, and an archive of the series next to it.
      File(p.join(series.path, 'Chapter 1', '001.jpg'))
        ..createSync(recursive: true)
        ..writeAsStringSync('page');
      other = Directory(p.join(series.parent.path, 'Other'));
      File(p.join(other.path, 'Chapter 1.cbz'))
        ..createSync(recursive: true)
        ..writeAsStringSync('archive');
    });

    tearDown(() => isar.close(deleteFromDisk: true));

    Future<void> delete(
      String name, {
      ItemType itemType = ItemType.manga,
      bool isDownload = true,
    }) async {
      final chapter = _chapter(name, id: 2)
        ..manga.value = _manga('Series', itemType: itemType);
      isar.writeTxnSync(
        () => isar.downloads.putSync(
          Download(
            id: 2,
            succeeded: 1,
            failed: 0,
            total: 1,
            isDownload: isDownload,
            isStartDownload: false,
          ),
        ),
      );
      await chapter.deleteDownloadedFiles();
      await dbWriteQueue.run(() {});
    }

    test('of a chapter with no name of its own leaves the series', () async {
      for (final name in _noFolder) {
        await delete(name);
        expect(
          File(p.join(series.path, 'Chapter 1', '001.jpg')).existsSync(),
          isTrue,
          reason: 'after deleting "$name"',
        );
        expect(other.existsSync(), isTrue, reason: 'after deleting "$name"');
      }
    });

    test('removes that chapter\'s own folder', () async {
      File(p.join(series.path, '_', '001.jpg')).createSync(recursive: true);
      await delete('');
      expect(Directory(p.join(series.path, '_')).existsSync(), isFalse);
    });

    test('does not follow "../" in a chapter name to another series', () async {
      await delete('../Other/Chapter 1');
      expect(File(p.join(other.path, 'Chapter 1.cbz')).existsSync(), isTrue);
    });

    group('with the same chapter in the local library', () {
      late File own;
      setUp(() async {
        // The user's own copy, not a download: same series, same name.
        own = File(p.join((await getLocalLibrary())!.path, 'Series', 'Ch.cbz'))
          ..createSync(recursive: true)
          ..writeAsStringSync('own');
      });

      test('removes the download and leaves the user\'s copy', () async {
        final download = File(p.join(series.path, 'Ch.cbz'))
          ..writeAsStringSync('download');
        await delete('Ch');
        expect(download.existsSync(), isFalse);
        expect(own.existsSync(), isTrue);
      });

      test('removes a download from 0.8.6 kept in the local library', () async {
        await delete('Ch');
        expect(own.existsSync(), isFalse);
      });

      test('leaves it for a download that never finished', () async {
        await delete('Ch', isDownload: false);
        expect(own.existsSync(), isTrue);
      });
    });

    test('of an episode removes its subtitles', () async {
      final chapter = _chapter('Ep: 1')
        ..manga.value = _manga('Series', itemType: ItemType.anime);
      final anime = (await StorageProvider().getMangaMainDirectory(chapter))!;
      // The downloader names the video and its subtitles after the name with
      // ':' made a space, the player and the subtitle search after the
      // chapter's folder, where it is '_'.
      for (final path in [
        'Ep  1.mp4',
        p.join('Ep  1_subtitles', 'en.srt'),
        p.join('Ep_ 1_subtitles', 'fr.srt'),
      ]) {
        File(p.join(anime.path, path)).createSync(recursive: true);
      }
      await delete('Ep: 1', itemType: ItemType.anime);
      expect(anime.existsSync(), isFalse);
      expect(anime.parent.existsSync(), isFalse);
    });

    group('of an episode', () {
      late Directory anime;
      late File segments;
      late File otherEpisode;
      setUp(() async {
        final chapter = _chapter('Ep 1', id: 2)
          ..manga.value = _manga('Series', itemType: ItemType.anime);
        anime = (await StorageProvider().getMangaMainDirectory(chapter))!;
        // What an HLS download cut short keeps for a retry, and another
        // episode's.
        segments = File(p.join(anime.path, '.tmp_hls_2_0123456789abcdef', 'x'))
          ..createSync(recursive: true);
        otherEpisode = File(
          p.join(anime.path, '.tmp_hls_3_0123456789abcdef', 'x'),
        )..createSync(recursive: true);
      });

      test('removes the segments it kept to resume from', () async {
        await delete('Ep 1', itemType: ItemType.anime, isDownload: false);
        expect(segments.existsSync(), isFalse);
        expect(otherEpisode.existsSync(), isTrue);
      });

      test('cancelled from the queue removes them too', () async {
        final chapter = _chapter('Ep 1', id: 2)
          ..manga.value = _manga('Series', itemType: ItemType.anime);
        chapter.cancelDownloads(2);
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (segments.existsSync() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(segments.existsSync(), isFalse);
        expect(otherEpisode.existsSync(), isTrue);
      });
    });

    test(
      'of a manga chapter leaves a chapter named "<it>_subtitles"',
      () async {
        final neighbour = File(p.join(series.path, 'Ch_subtitles', '001.jpg'))
          ..createSync(recursive: true);
        await delete('Ch');
        expect(neighbour.existsSync(), isTrue);
      },
    );

    group('leftover folder cleanup', () {
      test(
        'removes series folder with metadata, cover, marker and OS junk once '
        'last chapter is deleted, keeping sibling series in the same source',
        () async {
          // Remove the extra chapter from setUp so Chapter 2 is the only one.
          Directory(p.join(series.path, 'Chapter 1')).deleteSync(recursive: true);
          File(p.join(series.path, 'Chapter', '001.jpg'))
            ..createSync(recursive: true)
            ..writeAsStringSync('page');
          File(p.join(series.path, 'metadata.json')).writeAsStringSync('{}');
          File(p.join(series.path, 'cover.jpg')).writeAsBytesSync([0xFF, 0xD8]);
          File(p.join(series.path, pageCoverMarker)).writeAsStringSync('');
          File(p.join(series.path, '.DS_Store')).writeAsBytesSync([0]);

          await delete('Chapter');

          expect(series.existsSync(), isFalse);
          // Sibling series 'Other' is still under the same source directory.
          expect(series.parent.existsSync(), isTrue);
          expect(other.existsSync(), isTrue);
        },
      );

      test(
        'removes now-empty parent source directory when last series is deleted, '
        'keeping the media type directory',
        () async {
          Directory(p.join(series.path, 'Chapter 1')).deleteSync(recursive: true);
          other.deleteSync(recursive: true);
          File(p.join(series.path, 'Chapter.cbz')).writeAsBytesSync([1, 2]);
          File(p.join(series.path, 'metadata.json')).writeAsStringSync('{}');
          File(p.join(series.path, 'cover.webp')).writeAsBytesSync([1]);
          File(p.join(series.parent.path, '.DS_Store')).writeAsBytesSync([0]);

          await delete('Chapter');

          expect(series.existsSync(), isFalse);
          expect(series.parent.existsSync(), isFalse);
          // Media type root (downloads/Manga) stays in place.
          expect(series.parent.parent.existsSync(), isTrue);
          expect(p.basename(series.parent.parent.path), 'Manga');
        },
      );

      test(
        'keeps series folder and sidecars when another chapter or user file '
        'remains',
        () async {
          File(p.join(series.path, 'Chapter 2', '001.jpg'))
            ..createSync(recursive: true)
            ..writeAsStringSync('page');
          File(p.join(series.path, 'metadata.json')).writeAsStringSync('{}');
          File(p.join(series.path, 'cover.png')).writeAsBytesSync([1]);

          await delete('Chapter 2');

          // Chapter 1 from setUp is still there, so sidecars and folder stay.
          expect(series.existsSync(), isTrue);
          expect(File(p.join(series.path, 'metadata.json')).existsSync(), isTrue);
          expect(File(p.join(series.path, 'cover.png')).existsSync(), isTrue);

          // Remove Chapter 1 manually, add a non-sidecar user file, delete Ch 3.
          Directory(p.join(series.path, 'Chapter 1')).deleteSync(recursive: true);
          File(p.join(series.path, 'notes.txt')).writeAsStringSync('keep');
          File(p.join(series.path, 'Chapter 3.cbz')).writeAsBytesSync([1]);

          await delete('Chapter 3');

          expect(series.existsSync(), isTrue);
          expect(File(p.join(series.path, 'notes.txt')).existsSync(), isTrue);
          expect(File(p.join(series.path, 'metadata.json')).existsSync(), isTrue);
        },
      );

      test(
        'never treats a chapter directory named metadata.json or cover.jpg as '
        'a removable sidecar',
        () async {
          Directory(p.join(series.path, 'Chapter 1')).deleteSync(recursive: true);
          Directory(p.join(series.path, 'metadata.json')).createSync();
          File(p.join(series.path, 'Chapter 2.cbz')).writeAsBytesSync([1]);

          await delete('Chapter 2');

          expect(series.existsSync(), isTrue);
          expect(
            Directory(p.join(series.path, 'metadata.json')).existsSync(),
            isTrue,
          );
        },
      );

      test(
        'keeps series folder while another chapter of the same series is '
        'actively scheduled to download',
        () async {
          Directory(p.join(series.path, 'Chapter 1')).deleteSync(recursive: true);
          File(p.join(series.path, 'Chapter 2.cbz')).writeAsBytesSync([1]);
          File(p.join(series.path, 'metadata.json')).writeAsStringSync('{}');
          isar.writeTxnSync(
            () => isar.chapters.putSync(_chapter('Chapter 3', id: 99)),
          );
          scheduleDownload(99);
          addTearDown(() => unscheduleDownload(99));

          await delete('Chapter 2');

          expect(series.existsSync(), isTrue);
          expect(File(p.join(series.path, 'metadata.json')).existsSync(), isTrue);
        },
      );

      test(
        'pruneEmptyDownloadSeriesDirectory refuses to remove configured '
        'keepDirectories or paths outside stopAtDirectory',
        () {
          final stop = Directory(p.join(directory.path, 'downloads', 'Manga'))
            ..createSync(recursive: true);
          final kept = Directory(p.join(stop.path, 'Src (EN)', 'Kept'))
            ..createSync(recursive: true);
          File(p.join(kept.path, 'metadata.json')).writeAsStringSync('{}');

          expect(
            pruneEmptyDownloadSeriesDirectory(
              kept,
              stopAtDirectory: stop,
              keepDirectories: [kept.path],
            ),
            isFalse,
          );
          expect(kept.existsSync(), isTrue);

          final outside = Directory(p.join(directory.path, 'outside'))
            ..createSync(recursive: true);
          File(p.join(outside.path, 'metadata.json')).writeAsStringSync('{}');
          expect(
            pruneEmptyDownloadSeriesDirectory(outside, stopAtDirectory: stop),
            isFalse,
          );
          expect(outside.existsSync(), isTrue);
        },
      );

      test(
        'fetchMissingMangaCover does not recreate a series directory deleted '
        'while the cover request was in flight',
        () async {
          final overrides = HttpOverrides.current;
          HttpOverrides.global = null;
          addTearDown(() => HttpOverrides.global = overrides);

          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          final requestArrived = Completer<void>();
          final releaseCover = Completer<void>();
          final png = base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAI0lEQVR4nGP8//8/AymAiSTVDKMaiANMRKqDg1ENxACSQwkAVW0DHeN02ZEAAAAASUVORK5CYII=',
          );
          server.listen((request) async {
            if (!requestArrived.isCompleted) requestArrived.complete();
            await releaseCover.future;
            request.response.headers.contentType = ContentType('image', 'png');
            request.response.add(png);
            await request.response.close();
          });

          final tempSeries = Directory(p.join(directory.path, 'deleted-series'))
            ..createSync(recursive: true);
          final manga = _manga('Deleted')
            ..imageUrl = 'http://127.0.0.1:${server.port}/cover';

          final fetchFuture = fetchMissingMangaCover(
            manga: manga,
            directory: tempSeries,
          );
          await requestArrived.future.timeout(const Duration(seconds: 5));
          // Simulate user deleting the chapter & folder while cover is fetching.
          tempSeries.deleteSync(recursive: true);
          releaseCover.complete();
          await fetchFuture.timeout(const Duration(seconds: 5));

          expect(tempSeries.existsSync(), isFalse);
        },
      );
    });
  });
}
