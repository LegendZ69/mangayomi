// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/utils/library_membership.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

Manga _manga({
  bool favorite = true,
  int? dateAdded = 1000,
  List<int>? categories,
}) => Manga(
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
  favorite: favorite,
  dateAdded: dateAdded,
  categories: categories,
);

void main() {
  group('membershipOf and applyMembership', () {
    test('a snapshot puts back the flag, the date and the categories', () {
      final manga = _manga(categories: [1, 2]);
      final before = membershipOf(manga);
      manga
        ..favorite = false
        ..dateAdded = 0
        ..categories!.add(3);
      applyMembership(manga, before);
      expect(manga.favorite, isTrue);
      expect(manga.dateAdded, 1000);
      // The snapshot was a copy, not the list that changed.
      expect(manga.categories, [1, 2]);
    });

    test('a series filed nowhere stays filed nowhere', () {
      final manga = _manga(categories: null);
      final before = membershipOf(manga);
      manga.categories = [4];
      applyMembership(manga, before);
      expect(manga.categories, isNull);
    });
  });

  group('setInLibrary', () {
    late Directory dir;

    setUpAll(() async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = overrides;
      }
      dir = await Directory.systemTemp.createTemp('mangayomi-membership-');
      isar = await StorageProvider().initDB(dir.path);
    });

    tearDownAll(() async {
      await isar.close(deleteFromDisk: true);
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    Future<Manga> stored(Manga manga) async {
      await isar.writeTxn(() => isar.mangas.put(manga));
      return manga;
    }

    Manga reread(Manga manga) => isar.mangas.getSync(manga.id!)!;

    test(
      'taking a series out clears it, and Undo puts it back as it was',
      () async {
        final manga = await stored(_manga(categories: [1, 2]));

        final undo = await setInLibrary(manga, inLibrary: false);
        expect(reread(manga).favorite, isFalse);
        expect(reread(manga).dateAdded, 0);
        // Kept on the row, as the series page always did.
        expect(reread(manga).categories, [1, 2]);

        await undo();
        expect(reread(manga).favorite, isTrue);
        expect(reread(manga).dateAdded, 1000);
        expect(reread(manga).categories, [1, 2]);
      },
    );

    test('adding stamps when it joined, and Undo takes it out again', () async {
      final manga = await stored(_manga(favorite: false, dateAdded: null));
      final before = DateTime.now().millisecondsSinceEpoch;

      final undo = await setInLibrary(manga, inLibrary: true);
      expect(reread(manga).favorite, isTrue);
      expect(reread(manga).dateAdded, greaterThanOrEqualTo(before));

      await undo();
      expect(reread(manga).favorite, isFalse);
      expect(reread(manga).dateAdded, isNull);
    });

    test('Undo keeps what changed on the row meanwhile', () async {
      final manga = await stored(_manga());
      final undo = await setInLibrary(manga, inLibrary: false);
      final elsewhere = reread(manga)..name = 'Renamed';
      await isar.writeTxn(() => isar.mangas.put(elsewhere));

      await undo();
      expect(reread(manga).name, 'Renamed');
      expect(reread(manga).favorite, isTrue);
    });

    test('a second tap before the page redrew writes nothing', () async {
      // The page's object, already changed by the first tap.
      final manga = await stored(_manga());
      await setInLibrary(manga, inLibrary: false);
      // Only a save would carry this to the row.
      manga.name = 'Unsaved';

      // No toast either: it would replace the first one and its Undo.
      await setInLibraryWithUndo(manga, inLibrary: false);
      expect(reread(manga).name, 'Series');
      expect(reread(manga).favorite, isFalse);
    });

    test('Undo after the series was deleted does nothing', () async {
      final manga = await stored(_manga());
      final undo = await setInLibrary(manga, inLibrary: false);
      await isar.writeTxn(() => isar.mangas.delete(manga.id!));

      await undo();
      expect(isar.mangas.getSync(manga.id!), isNull);
    });

    test(
      'removing from library cleans up a leftover metadata/cover-only folder '
      'while keeping a folder that still has downloaded chapters',
      () async {
        final previousPaths = PathProviderPlatform.instance;
        final docs = Directory.systemTemp.createTempSync('membership-docs-');
        PathProviderPlatform.instance = _Paths(docs.path);
        addTearDown(() {
          PathProviderPlatform.instance = previousPaths;
          if (docs.existsSync()) docs.deleteSync(recursive: true);
        });

        final stale = await stored(_manga()..name = 'Stale Series');
        final staleDir = (await StorageProvider().getMangaMainDirectoryForManga(
          stale,
        ))!;
        staleDir.createSync(recursive: true);
        File(p.join(staleDir.path, 'cover.jpg')).writeAsBytesSync([0xFF, 0xD8]);
        File(p.join(staleDir.path, 'metadata.json')).writeAsStringSync('{}');

        await setInLibrary(stale, inLibrary: false);
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (staleDir.existsSync() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(staleDir.existsSync(), isFalse);
        expect(staleDir.parent.existsSync(), isFalse);

        final active = await stored(_manga()..name = 'Active Series');
        final activeDir = (await StorageProvider()
            .getMangaMainDirectoryForManga(active))!;
        File(p.join(activeDir.path, 'Chapter 1', '001.jpg'))
          ..createSync(recursive: true)
          ..writeAsStringSync('page');
        File(p.join(activeDir.path, 'cover.jpg')).writeAsBytesSync([1]);
        File(p.join(activeDir.path, 'metadata.json')).writeAsStringSync('{}');

        await setInLibrary(active, inLibrary: false);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(activeDir.existsSync(), isTrue);
        expect(
          File(p.join(activeDir.path, 'Chapter 1', '001.jpg')).existsSync(),
          isTrue,
        );
      },
    );
  });
}
