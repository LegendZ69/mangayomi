import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/library_filter_provider.dart';

Manga _entry(
  String? name, {
  String source = 'Source',
  bool isLocalArchive = false,
}) => Manga(
  source: source,
  author: null,
  artist: null,
  genre: const [],
  imageUrl: null,
  lang: 'en',
  link: '/$name',
  name: name,
  status: Status.ongoing,
  description: null,
  sourceId: null,
  favorite: true,
  isLocalArchive: isLocalArchive,
);

void main() {
  group('compareLibraryManga', () {
    List<String?> sorted(List<Manga> entries, int sortType) =>
        (entries..sort((a, b) => compareLibraryManga(a, b, sortType)))
            .map((m) => m.name)
            .toList();

    test('names are ordered without regard to case', () {
      expect(sorted([_entry('Zom 100'), _entry('eden'), _entry('Akira')], 0), [
        'Akira',
        'eden',
        'Zom 100',
      ]);
    });

    test('an entry without a name sorts first instead of throwing', () {
      // A synced row, a restored one or a local folder's metadata file can
      // leave the name null, and alphabetical is the default sort.
      expect(sorted([_entry('Akira'), _entry(null)], 0), [null, 'Akira']);
    });

    test('a missing date counts as zero from either side', () {
      final never = _entry('never')
        ..lastRead = null
        ..lastUpdate = null
        ..dateAdded = null;
      final once = _entry('once')
        ..lastRead = 5
        ..lastUpdate = 5
        ..dateAdded = 5;
      for (final sortType in [1, 2, 6]) {
        expect(compareLibraryManga(never, once, sortType), isNegative);
        expect(compareLibraryManga(once, never, sortType), isPositive);
        expect(compareLibraryManga(never, never, sortType), 0);
      }
    });
  });

  group('filteredLibraryManga', () {
    late Directory directory;
    late ProviderContainer container;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      // The binding answers every request with a 400: step out of it for the
      // one download of the Isar core.
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = overrides;
      }
    });

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('library_filter');
      isar = await Isar.open(
        [MangaSchema, ChapterSchema],
        directory: directory.path,
        name: 'library_filter_${directory.path.hashCode}',
      );
      // No Download and no Track rows: what the filters fall back to.
      container = ProviderContainer(
        overrides: [
          downloadedChapterIdsProvider.overrideWith(
            (ref) => Stream.value(const <int>{}),
          ),
          trackedMangaIdsProvider.overrideWith(
            (ref) => Stream.value(const <int>{}),
          ),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await isar.close(deleteFromDisk: true);
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    /// Stores [entry] with one chapter per flag in [read], and returns it as
    /// the library stream would hand it over.
    Manga stored(Manga entry, List<bool> read) {
      isar.writeTxnSync(() {
        isar.mangas.putSync(entry);
        for (var i = 0; i < read.length; i++) {
          final chapter = Chapter(
            mangaId: entry.id,
            name: 'Chapter ${i + 1}',
            isRead: read[i],
          )..manga.value = entry;
          isar.chapters.putSync(chapter);
          chapter.manga.saveSync();
        }
      });
      return isar.mangas.getSync(entry.id!)!;
    }

    List<String?> filtered(
      List<Manga> data, {
      int download = 0,
      int unread = 0,
      int started = 0,
      bool downloadedOnly = false,
    }) => container
        .read(
          filteredLibraryMangaProvider(
            data: data,
            downloadFilterType: download,
            unreadFilterType: unread,
            startedFilterType: started,
            bookmarkedFilterType: 0,
            completedFilterType: 0,
            trackingFilterType: 0,
            sortType: 0,
            downloadedOnly: downloadedOnly,
            searchQuery: '',
            ignoreFiltersOnSearch: false,
            sourceIds: const [],
            settings: Settings(),
          ),
        )
        .map((m) => m.name)
        .toList();

    test('Started is about what has been read, not what is left', () {
      final data = [
        stored(_entry('untouched'), [false, false]),
        stored(_entry('halfway'), [true, false]),
        stored(_entry('finished'), [true, true]),
      ];

      expect(filtered(data, started: 1), ['finished', 'halfway']);
      expect(filtered(data, started: 2), ['untouched']);
      // Unread keeps its own meaning next to it.
      expect(filtered(data, unread: 1), ['halfway', 'untouched']);
      expect(filtered(data, unread: 2), ['finished']);
    });

    test('Unread and Started apply together', () {
      final data = [
        stored(_entry('untouched'), [false, false]),
        stored(_entry('halfway'), [true, false]),
        stored(_entry('finished'), [true, true]),
      ];

      expect(filtered(data, unread: 1, started: 1), ['halfway']);
      expect(filtered(data, unread: 2, started: 1), ['finished']);
      expect(filtered(data, unread: 1, started: 2), ['untouched']);
      expect(filtered(data, unread: 2, started: 2), isEmpty);
    });

    test('a chapter without a read flag is unread, not a crash', () {
      final entry = stored(_entry('synced'), [true]);
      isar.writeTxnSync(() {
        final chapter = Chapter(mangaId: entry.id, name: 'Chapter 2')
          ..isRead = null
          ..manga.value = entry;
        isar.chapters.putSync(chapter);
        chapter.manga.saveSync();
      });
      final data = [isar.mangas.getSync(entry.id!)!];

      expect(filtered(data, unread: 1), ['synced']);
      expect(filtered(data, started: 1), ['synced']);
    });

    test('a local entry is on the device, so it counts as downloaded', () {
      final data = [
        stored(_entry('folder', source: 'local', isLocalArchive: true), [
          false,
        ]),
        stored(_entry('import', source: 'archive', isLocalArchive: true), [
          false,
        ]),
        stored(_entry('online'), [false]),
        // Kept as a local archive too, but played from the swarm.
        stored(_entry('torrent', source: 'torrent', isLocalArchive: true), [
          false,
        ]),
      ];

      expect(filtered(data, downloadedOnly: true), ['folder', 'import']);
      expect(filtered(data, download: 1), ['folder', 'import']);
      expect(filtered(data, download: 2), ['online', 'torrent']);
    });
  });
}
