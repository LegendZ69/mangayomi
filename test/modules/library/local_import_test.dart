// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/modules/library/providers/local_import_utils.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shiori/shiori.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

// A 16x16 PNG, and others told apart by trailing bytes.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAI0lEQVR4nGP8//8/AymAiSTVDKMaiANMRKqDg1ENxACSQwkAVW0DHeN02ZEAAAAASUVORK5CYII=',
);
List<int> _page(int n) => [..._png, ...List.filled(n, 0)];

/// A .cbz of one page.
List<int> _cbz(List<int> page) => ZipEncoder().encodeBytes(
  Archive()..addFile(ArchiveFile('001.png', page.length, page)),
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

  group('looksLikeOneSeries', () {
    test('names that differ only in their numbers are one series', () {
      expect(looksLikeOneSeries(['Ch 01', 'Ch 02']), isTrue);
      expect(looksLikeOneSeries(['Vol 1 Ch 9', 'Vol 2  Ch 10.5']), isTrue);
      expect(looksLikeOneSeries(['Series - 001', 'series - 12']), isTrue);
    });

    test('unrelated names are a series each', () {
      expect(looksLikeOneSeries(['[A] X', '[B] Y']), isFalse);
      expect(looksLikeOneSeries(['Oneshot', 'Another oneshot']), isFalse);
      expect(looksLikeOneSeries(['Ch 01', 'Ch 02', 'Extra']), isFalse);
    });

    test('a single name has nothing to differ from', () {
      expect(looksLikeOneSeries(['Anything 3']), isTrue);
    });

    test('names outside ASCII compare as written', () {
      expect(looksLikeOneSeries(['第1話', '第2話']), isTrue);
      expect(looksLikeOneSeries(['第０１話', '第１０話']), isTrue);
      expect(looksLikeOneSeries(['進撃の巨人 01', 'ワンピース 01']), isFalse);
    });
  });

  group('where a folder can be picked', () {
    test('macOS takes it in the files picker, Windows and Linux in a button '
        'of their own, a phone nowhere', () {
      bool button(TargetPlatform platform) =>
          importHasFolderButton(ItemType.manga, platform);
      bool picker(TargetPlatform platform) =>
          importPickerTakesFolders(ItemType.manga, platform);

      expect(picker(TargetPlatform.macOS), isTrue);
      expect(button(TargetPlatform.macOS), isFalse);
      for (final desktop in [TargetPlatform.windows, TargetPlatform.linux]) {
        expect(button(desktop), isTrue);
        expect(picker(desktop), isFalse);
      }
      for (final phone in [TargetPlatform.android, TargetPlatform.iOS]) {
        expect(button(phone), isFalse);
        expect(picker(phone), isFalse);
      }
    });

    test('only a manga chapter can be a folder of images', () {
      for (final type in [ItemType.anime, ItemType.novel]) {
        for (final platform in TargetPlatform.values) {
          expect(importHasFolderButton(type, platform), isFalse);
          expect(importPickerTakesFolders(type, platform), isFalse);
        }
      }
    });
  });

  group('files on disk', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('local_import'));

    tearDown(() => dir.deleteSync(recursive: true));

    File write(String path, List<int> bytes) => File(p.join(dir.path, path))
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);

    test('the same path is the same file, however it is spelled', () {
      final file = write('a/Vol 01.cbz', [1, 2, 3]);

      expect(sameImportedFile(file.path, [file.path]), isTrue);
      expect(
        sameImportedFile(p.join(dir.path, 'a', '..', 'a', 'Vol 01.cbz'), [
          file.path,
        ]),
        isTrue,
      );
      expect(
        importPathKey('/private/var/x/a.cbz'),
        importPathKey('/var/x/a.cbz'),
      );
    });

    test('a file of the same name and length elsewhere is the same file', () {
      final first = write('a/Vol 01.cbz', [1, 2, 3]);
      final copy = write('b/Vol 01.cbz', [1, 2, 3]);
      final other = write('c/Vol 01.cbz', [1, 2, 3, 4]);

      expect(sameImportedFile(copy.path, [first.path]), isTrue);
      expect(sameImportedFile(other.path, [first.path]), isFalse);
      // A chapter whose file is gone proves nothing.
      expect(
        sameImportedFile(copy.path, [p.join(dir.path, 'gone', 'Vol 01.cbz')]),
        isFalse,
      );
    });

    test("a picker's copy is not known by its path: iOS writes every file of "
        'one name to the same one', () {
      final picked = write('tmp/Vol 01.cbz', [1, 2, 3]);
      final kept = write('kept/1/Vol 01.cbz', [1, 2, 3]);

      expect(sameImportedFile(picked.path, [picked.path], copy: true), isFalse);
      expect(
        sameImportedFile(picked.path, [picked.path, kept.path], copy: true),
        isTrue,
      );
    });

    test('a folder is only ever itself', () {
      final folder = Directory(p.join(dir.path, 'Gallery'))..createSync();
      final twin = Directory(p.join(dir.path, 'x', 'Gallery'))
        ..createSync(recursive: true);

      expect(sameImportedFile(folder.path, [folder.path]), isTrue);
      expect(sameImportedFile(folder.path, [twin.path]), isFalse);
    });

    test('isWithinAny tells a picker copy from a file of the user', () {
      final tmp = p.join(dir.path, 'tmp');
      expect(isWithinAny(p.join(tmp, 'a.cbz'), [tmp]), isTrue);
      expect(isWithinAny(p.join(tmp, '1', 'a.cbz'), ['/nowhere', tmp]), isTrue);
      expect(isWithinAny(p.join(dir.path, 'tmp2', 'a.cbz'), [tmp]), isFalse);
      expect(isWithinAny(tmp, [tmp]), isFalse);
      expect(isWithinAny('/private/var/c/tmp/a.cbz', ['/var/c/tmp']), isTrue);
    });

    test('a kept copy gets a folder of its own, and leaves the temporary '
        'folder', () async {
      final home = Directory(p.join(dir.path, 'imported'));
      final first = write('tmp/Vol 01.cbz', [1]);
      final keptFirst = await keepPickedCopy(first.path, home, '1');
      final second = write('tmp/Vol 01.cbz', [2, 2]);
      final keptSecond = await keepPickedCopy(second.path, home, '2');

      expect(keptFirst, p.join(home.path, '1', 'Vol 01.cbz'));
      expect(File(keptFirst).readAsBytesSync(), [1]);
      expect(File(keptSecond).readAsBytesSync(), [2, 2]);
      expect(File(p.join(dir.path, 'tmp', 'Vol 01.cbz')).existsSync(), isFalse);
    });

    test('with copy, the temporary file stays for whoever still reads '
        'it', () async {
      final home = Directory(p.join(dir.path, 'imported'));
      final picked = write('tmp/Vol 01.cbz', [1]);

      final kept = await keepPickedCopy(picked.path, home, '1', copy: true);

      expect(File(kept).readAsBytesSync(), [1]);
      expect(picked.existsSync(), isTrue);
    });

    test('the folders no chapter reads are the unused ones, whichever way '
        'the path is stored', () {
      final home = Directory(p.join(dir.path, 'local', '.imported'));
      for (final id in ['1', '2', '3', '4']) {
        write('local/.imported/$id/a.cbz', [1]);
      }
      // A stray file is not a folder of ours.
      write('local/.imported/notes.txt', [1]);

      final unused = unusedImportDirs(home, [
        p.join(home.path, '1', 'a.cbz'),
        'local/.imported/2/a.cbz',
        r'local\.imported\3\a.cbz',
        '/somewhere/else/b.cbz',
      ]);

      expect(unused.map((d) => p.basename(d.path)), ['4']);
      expect(
        unusedImportDirs(Directory(p.join(dir.path, 'none')), []),
        isEmpty,
      );
    });

    test('a kept copy is stored relative to the local folder it is in', () {
      final local = LocalFolder(name: 'local', path: p.join(dir.path, 'local'));
      expect(
        getLocalVirtualPath(
          local,
          p.join(dir.path, 'local', '.imported', '17', 'Vol 01.cbz'),
        ),
        'local/.imported/17/Vol 01.cbz',
      );
    });
  });

  group('importArchivesFromFile', () {
    late Directory dir;
    late ProviderContainer container;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('local-import-');
      final previousPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(dir.path);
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
        directory: dir.path,
        name: 'local_import_${dir.path.hashCode}',
      );
      isar.writeTxnSync(() => isar.settings.putSync(Settings()));
      // As in main.dart: a provider that failed is not run again.
      container = ProviderContainer(retry: (_, _) => null);
    });

    tearDown(() async {
      importsHomeForTest = null;
      localImportPickerForTest = null;
      CrashReports.resetForTest();
      container.dispose();
      await dbWriteQueue.run(() {});
      await isar.close(deleteFromDisk: true);
      await dir.delete(recursive: true);
    });

    String write(String path, List<int> bytes) {
      final file = File(p.join(dir.path, path))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      return file.path;
    }

    Future<LocalImportResult> import(
      List<String>? paths, {
      Manga? into,
      bool onePerFile = false,
      ItemType itemType = ItemType.manga,
    }) => container.read(
      importArchivesFromFileProvider(
        into,
        itemType: itemType,
        init: into == null,
        paths: paths,
        onePerFile: onePerFile,
      ).future,
    );

    List<Manga> series() => isar.mangas.where().findAllSync();
    List<Chapter> chaptersOf(Manga manga) =>
        isar.chapters.filter().mangaIdEqualTo(manga.id).findAllSync();

    List<String> three() => [
      write('picked/[A] First.cbz', _cbz(_page(1))),
      write('picked/[B] Second.cbz', _cbz(_page(2))),
      write('picked/[C] Third.cbz', _cbz(_page(3))),
    ];

    test('one per file: a series for each, with its own name and '
        'cover', () async {
      final paths = three();

      final result = await import(paths, onePerFile: true);

      expect(result.mangaIds, hasLength(3));
      expect(result.chapterCount, 3);
      expect(result.skipped, isEmpty);
      expect(result.failed, isEmpty);
      final all = series();
      expect(all.map((m) => m.name), {'[A] First', '[B] Second', '[C] Third'});
      expect(all.map((m) => m.id), unorderedEquals(result.mangaIds));
      for (final (index, name) in ['[A] First', '[B] Second'].indexed) {
        final manga = all.firstWhere((m) => m.name == name);
        expect(manga.customCoverImage, _page(index + 1));
        expect(manga.favorite, isTrue);
        expect(manga.isLocalArchive, isTrue);
        expect(manga.source, 'archive');
        expect(chaptersOf(manga).single.archivePath, paths[index]);
        expect(chaptersOf(manga).single.name, name);
      }
    });

    test('by default: one series named after the first file, a chapter per '
        'file', () async {
      final paths = three();

      final result = await import(paths);

      expect(result.mangaIds, hasLength(1));
      expect(result.chapterCount, 3);
      final manga = series().single;
      expect(manga.name, '[A] First');
      expect(manga.customCoverImage, _page(1));
      expect(
        chaptersOf(manga).map((c) => c.archivePath),
        unorderedEquals(paths),
      );
    });

    test('the same files again are skipped, and said so', () async {
      final paths = three();
      await import(paths, onePerFile: true);

      final again = await import([...paths], onePerFile: true);
      final asOne = await import([...paths]);

      for (final result in [again, asOne]) {
        expect(result.mangaIds, isEmpty);
        expect(result.chapterCount, 0);
        expect(result.skipped, unorderedEquals(paths));
        expect(result.failed, isEmpty);
      }
      expect(series(), hasLength(3));
      expect(isar.chapters.countSync(), 3);
    });

    test('a copy of an imported file is skipped, another file of that name '
        'is not', () async {
      final first = write('a/Vol 01.cbz', _cbz(_page(1)));
      final copy = write('b/Vol 01.cbz', _cbz(_page(1)));
      final other = write('c/Vol 01.cbz', _cbz(_page(40)));
      await import([first]);

      final result = await import([copy, other], onePerFile: true);

      expect(result.skipped, [copy]);
      expect(result.mangaIds, hasLength(1));
      expect(
        isar.chapters.where().findAllSync().map((c) => c.archivePath),
        unorderedEquals([first, other]),
      );
    });

    test('a file picked twice in one go is imported once', () async {
      final path = write('a/Vol 01.cbz', _cbz(_page(1)));

      final result = await import([path, path]);

      expect(result.chapterCount, 1);
      expect(result.skipped, [path]);
    });

    test('a folder of images is a one-shot whose chapter is the '
        'folder', () async {
      write('picked/My Gallery v1.5/002.png', _page(2));
      write('picked/My Gallery v1.5/001.png', _page(1));
      final folder = p.join(dir.path, 'picked', 'My Gallery v1.5');

      final result = await import([folder]);

      expect(result.chapterCount, 1);
      final manga = series().single;
      // The whole name: what follows the dot is not an extension.
      expect(manga.name, 'My Gallery v1.5');
      expect(manga.customCoverImage, _page(1));
      expect(chaptersOf(manga).single.archivePath, folder);
      expect(chaptersOf(manga).single.name, 'My Gallery v1.5');
      // And is known the next time.
      expect((await import([folder])).skipped, [folder]);
    });

    test('deleting a picked folder from the device takes its pages and '
        'nothing else', () async {
      // ~/Pictures/Trip: pages, and what is not a page.
      write('Pictures/Trip/001.png', _page(1));
      write('Pictures/Trip/002.png', _page(2));
      final notes = write('Pictures/Trip/notes.txt', [1]);
      final raw = write('Pictures/Trip/RAW/001.png', _page(3));
      final sibling = write('Pictures/elsewhere.png', _page(4));
      final folder = p.join(dir.path, 'Pictures', 'Trip');
      await import([folder]);

      final above = await deleteImport(series().single, '');

      // Nothing for the caller to remove once empty.
      expect(above, isEmpty);
      expect(Directory(folder).listSync().map((e) => p.basename(e.path)), {
        'notes.txt',
        'RAW',
      });
      expect(File(notes).existsSync(), isTrue);
      expect(File(raw).existsSync(), isTrue);
      expect(File(sibling).existsSync(), isTrue);
    });

    test('a picked folder left empty goes, the folder above it '
        'stays', () async {
      write('Pictures/Trip/001.png', _page(1));
      final folder = p.join(dir.path, 'Pictures', 'Trip');
      await import([folder]);

      final above = await deleteImport(series().single, '');

      expect(above, isEmpty);
      expect(Directory(folder).existsSync(), isFalse);
      // Empty now, and still the user's.
      expect(Directory(p.join(dir.path, 'Pictures')).existsSync(), isTrue);
    });

    test('a picked file goes, the folder of the user it lay in '
        'stays', () async {
      final file = write('Comics/Vol 01.cbz', _cbz(_page(1)));
      await import([file]);

      final above = await deleteImport(series().single, '');

      expect(File(file).existsSync(), isFalse);
      expect(above, isEmpty);
    });

    test('a folder without images is reported and writes nothing', () async {
      write('picked/Empty/readme.txt', [1]);
      final folder = p.join(dir.path, 'picked', 'Empty');

      final result = await import([folder]);

      expect(result.failed.single.path, folder);
      expect('${result.failed.single.error}', contains('No images found'));
      expect(result.nothingButFailures, isTrue);
      expect(result.mangaIds, isEmpty);
      expect(series(), isEmpty);
      expect(isar.chapters.countSync(), 0);
    });

    test('a file that cannot be read does not stop the others, and the '
        'series is named after the first that got in', () async {
      final broken = write('picked/Ch 01.cbz', [1, 2, 3]);
      final second = write('picked/Ch 02.cbz', _cbz(_page(2)));
      final third = write('picked/Ch 03.cbz', _cbz(_page(3)));

      final result = await import([broken, second, third]);

      expect(result.failed.single.path, broken);
      expect(result.nothingButFailures, isFalse);
      expect(result.chapterCount, 2);
      final manga = series().single;
      expect(manga.name, 'Ch 02');
      expect(manga.customCoverImage, _page(2));
      expect(chaptersOf(manga), hasLength(2));
    });

    test('adding to a series, only its own files are already there', () async {
      final shared = write('picked/Extra.cbz', _cbz(_page(1)));
      await import([shared]);
      final target = Manga(
        source: 'archive',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: '',
        lang: '',
        link: '',
        name: 'Target',
        status: Status.unknown,
        description: '',
        isLocalArchive: true,
        sourceId: null,
        favorite: true,
      );
      isar.writeTxnSync(() => isar.mangas.putSync(target));

      final added = await import([shared], into: target);
      final again = await import([shared], into: target);

      // Its own series elsewhere does not keep it out of this one.
      expect(added.chapterCount, 1);
      expect(added.mangaIds, isEmpty);
      expect(again.chapterCount, 0);
      expect(again.skipped, [shared]);
      final stored = isar.mangas.getSync(target.id!)!;
      expect(chaptersOf(stored).single.archivePath, shared);
      // Adding chapters leaves the series' name and cover alone.
      expect(stored.name, 'Target');
      expect(stored.customCoverImage, isNull);
    });

    test('videos import by path, an episode each', () async {
      final paths = [
        write('picked/Show 01.mkv', [1]),
        write('picked/Show 02.mkv', [2, 2]),
      ];

      final result = await import(paths, itemType: ItemType.anime);

      expect(result.chapterCount, 2);
      final manga = series().single;
      expect(manga.name, 'Show 01');
      expect(manga.itemType, ItemType.anime);
      expect(chaptersOf(manga).map((c) => c.name), {'Show 01', 'Show 02'});
    });

    test('without paths the picker is asked, and nothing picked is nothing '
        'imported', () async {
      final path = write('picked/Vol 01.cbz', _cbz(_page(1)));
      var answer = <String>[];
      localImportPickerForTest = (itemType, {folder = false}) async => answer;

      final nothing = await import(null);
      expect(nothing.chapterCount, 0);
      expect(series(), isEmpty);

      // A run that has ended is only disposed of a moment later.
      await Future<void>.delayed(Duration.zero);
      container.invalidate(importArchivesFromFileProvider);
      answer = [path];
      final result = await import(null);
      expect(result.chapterCount, 1);
      expect(series().single.name, 'Vol 01');
    });

    group('on a phone', () {
      late Directory home;
      late String pickerDir;

      setUp(() {
        home = Directory(p.join(dir.path, 'files', 'imported'));
        pickerDir = p.join(dir.path, 'cache', 'file_picker');
        importsHomeForTest = () async =>
            ImportsHome(dir: home, pickerDirs: [pickerDir]);
      });

      test("the picker's copy is moved to where it stays, and that is what "
          'the chapter reads', () async {
        final picked = write('cache/file_picker/1/Vol 01.cbz', _cbz(_page(1)));

        final result = await import([picked]);

        expect(result.chapterCount, 1);
        final stored = chaptersOf(series().single).single.archivePath!;
        expect(p.isWithin(home.path, stored), isTrue);
        expect(p.basename(stored), 'Vol 01.cbz');
        expect(File(stored).readAsBytesSync(), _cbz(_page(1)));
        expect(File(picked).existsSync(), isFalse);
      });

      test('a file of the user, outside the picker\'s folder, stays where it '
          'is', () async {
        final own = write('documents/Vol 01.cbz', _cbz(_page(1)));

        await import([own]);

        expect(chaptersOf(series().single).single.archivePath, own);
        expect(File(own).existsSync(), isTrue);
        expect(home.existsSync(), isFalse);
      });

      test('the same file picked again is a new copy, known by name and '
          'length', () async {
        await import([write('cache/file_picker/1/Vol 01.cbz', _cbz(_page(1)))]);
        final again = write('cache/file_picker/2/Vol 01.cbz', _cbz(_page(1)));
        final other = write('cache/file_picker/3/Vol 01.cbz', _cbz(_page(9)));

        final result = await import([again, other], onePerFile: true);

        expect(result.skipped, [again]);
        expect(result.mangaIds, hasLength(1));
        expect(series(), hasLength(2));
        // Two files of one name, each in a folder of its own.
        expect(home.listSync(), hasLength(2));
      });

      test('an entry from before copies were kept still reads the temporary '
          'file it shares', () async {
        // iOS: every "Vol 01.cbz" is written to the same temporary path.
        final shared = write('cache/file_picker/Vol 01.cbz', _cbz(_page(1)));
        importsHomeForTest = null;
        await import([shared]);
        importsHomeForTest = () async =>
            ImportsHome(dir: home, pickerDirs: [pickerDir]);

        final result = await import([shared], onePerFile: true);

        // The path says nothing about what is in it now: imported, not
        // skipped, and the old entry is not left without a file.
        expect(result.mangaIds, hasLength(1));
        expect(File(shared).existsSync(), isTrue);
        final paths = isar.chapters
            .where()
            .findAllSync()
            .map((c) => c.archivePath!)
            .toList();
        expect(paths, contains(shared));
        expect(
          paths.where((path) => p.isWithin(home.path, path)),
          hasLength(1),
        );
      });

      test('a copy whose series is gone is deleted, one in use is '
          'not', () async {
        final first = await import([
          write('cache/file_picker/1/Gone.cbz', _cbz(_page(1))),
        ]);
        await import([write('cache/file_picker/2/Kept.cbz', _cbz(_page(2)))]);
        expect(home.listSync(), hasLength(2));

        // Removed from the library, or the import undone.
        await mangaRepository.wipeMangas([
          isar.mangas.getSync(first.mangaIds.single)!,
        ]);
        await sweepImportedCopies();

        final left = home.listSync().whereType<Directory>().toList();
        expect(left, hasLength(1));
        expect(File(p.join(left.single.path, 'Kept.cbz')).existsSync(), isTrue);
        expect(
          chaptersOf(series().single).single.archivePath,
          p.join(left.single.path, 'Kept.cbz'),
        );
      });

      test('the next import clears what an earlier one left behind', () async {
        final orphan = Directory(p.join(home.path, '17'))
          ..createSync(recursive: true);
        File(p.join(orphan.path, 'Left.cbz')).writeAsBytesSync([1]);

        await import([write('cache/file_picker/1/New.cbz', _cbz(_page(1)))]);

        expect(orphan.existsSync(), isFalse);
        expect(home.listSync(), hasLength(1));
      });

      test('in the default local folder, the path is stored relative to it '
          'and opens from there', () async {
        // The iOS layout: the container's absolute path does not last.
        final local = (await getDefaultLocalFolder())!;
        home = Directory(p.join(local.path!, '.imported'));
        importsHomeForTest = () async =>
            ImportsHome(dir: home, pickerDirs: [pickerDir], root: local);
        final picked = write('cache/file_picker/Vol 01.cbz', _cbz(_page(1)));

        await import([picked]);

        final stored = chaptersOf(series().single).single.archivePath!;
        expect(stored, startsWith('local/.imported/'));
        expect(stored, endsWith('/Vol 01.cbz'));
        final resolved = await resolveLocalArchivePath(stored);
        expect(File(resolved).readAsBytesSync(), _cbz(_page(1)));
        expect(File(picked).existsSync(), isFalse);
        // Known again by name and length, through the relative path.
        final again = write('cache/file_picker/Vol 01.cbz', _cbz(_page(1)));
        expect((await import([again])).skipped, [again]);
        // And in use, for the sweep.
        await sweepImportedCopies();
        expect(File(resolved).existsSync(), isTrue);
      });
    });
  });

  group('the import dialog', () {
    late BuildContext hostContext;
    // What the dialog asked the import for.
    final calls = <({Manga? into, List<String>? paths, bool onePerFile})>[];
    var answer = const LocalImportResult();

    Widget host({List<Override> overrides = const []}) => ProviderScope(
      retry: (_, _) => null,
      overrides: [
        importArchivesFromFileProvider.overrideWith((ref, arg) async {
          calls.add((
            into: arg.$1,
            paths: arg.paths,
            onePerFile: arg.onePerFile,
          ));
          return answer;
        }),
        ...overrides,
      ],
      child: MaterialApp(
        theme: buildShioriTheme(
          brightness: Brightness.light,
          colors: FlexColor.schemesList[2].light,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        builder: BotToastInit(),
        navigatorObservers: [BotToastNavigatorObserver()],
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            hostContext = context;
            return const Scaffold(body: Text('library'));
          },
        ),
      ),
    );

    void pick(List<String> paths) =>
        localImportPickerForTest = (itemType, {folder = false}) async => paths;

    Future<void> open(WidgetTester tester, {List<String>? picked}) async {
      if (picked != null) pick(picked);
      await tester.pumpWidget(host());
      showImportLocalDialog(hostContext, ItemType.manga);
      await tester.pumpAndSettle();
    }

    /// Presses Files and waits for the question. Not until all is still:
    /// the dialog under the sheet spins for as long as the sheet is up.
    Future<void> pressFilesAndWait(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> letToastsGo(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
    }

    setUp(() {
      calls.clear();
      answer = const LocalImportResult();
    });

    tearDown(() {
      localImportPickerForTest = null;
      CrashReports.resetForTest();
    });

    testWidgets('one file is imported without a question', (tester) async {
      await open(tester, picked: ['/comics/Vol 01.cbz']);

      await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
      await tester.pumpAndSettle();

      expect(calls.single.paths, ['/comics/Vol 01.cbz']);
      expect(calls.single.onePerFile, isFalse);
      expect(find.text('Import Local file'), findsNothing);
    });

    testWidgets('several unrelated files ask, separate series first, and '
        'the answer is what gets imported', (tester) async {
      answer = const LocalImportResult(
        mangaIds: [1, 2],
        chapterCount: 2,
        skipped: ['/comics/[C] Z.cbz'],
      );
      await open(
        tester,
        picked: ['/comics/[A] X.cbz', '/comics/[B] Y.cbz', '/comics/[C] Z.cbz'],
      );

      await pressFilesAndWait(tester);

      expect(find.text('3 files'), findsOne);
      expect(find.text('One series per file, named after the file'), findsOne);
      expect(find.text('All 3 files in it, named after [A] X'), findsOne);
      expect(calls, isEmpty);
      // The likelier answer is the one marked.
      final separate = find.ancestor(
        of: find.text('3 separate series'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(
          of: separate,
          matching: find.byIcon(Symbols.check_rounded),
        ),
        findsOne,
      );

      await tester.tap(find.text('3 separate series'));
      await tester.pumpAndSettle();

      expect(calls.single.onePerFile, isTrue);
      expect(calls.single.paths, hasLength(3));
      expect(find.text('Import Local file'), findsNothing);
      // What happened, in one toast: the count is not repeated as chapters.
      expect(
        find.text(
          '2 series imported\n'
          '1 file was already imported and was skipped',
        ),
        findsOne,
      );
      expect(find.text('Undo'), findsOne);
      await letToastsGo(tester);
    });

    testWidgets('numbered files of one name ask with one series first', (
      tester,
    ) async {
      answer = const LocalImportResult(mangaIds: [1], chapterCount: 2);
      await open(tester, picked: ['/comics/Ch 01.cbz', '/comics/Ch 02.cbz']);

      await pressFilesAndWait(tester);

      final one = find.ancestor(
        of: find.text('One series'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: one, matching: find.byIcon(Symbols.check_rounded)),
        findsOne,
      );
      await tester.tap(find.text('One series'));
      await tester.pumpAndSettle();

      expect(calls.single.onePerFile, isFalse);
      expect(find.text('1 series imported · 2 chapters added'), findsOne);
      await letToastsGo(tester);
    });

    testWidgets('dismissing the question imports nothing', (tester) async {
      await open(tester, picked: ['/comics/[A] X.cbz', '/comics/[B] Y.cbz']);

      await pressFilesAndWait(tester);
      expect(find.text('2 files'), findsOne);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(calls, isEmpty);
      expect(find.text('2 files'), findsNothing);
      expect(find.text('Import Local file'), findsNothing);
      expect(find.byType(ShioriToastCard), findsNothing);
    });

    testWidgets('files that were all there already say so, with nothing to '
        'undo', (tester) async {
      answer = const LocalImportResult(skipped: ['/comics/Vol 01.cbz']);
      await open(tester, picked: ['/comics/Vol 01.cbz']);

      await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
      await tester.pumpAndSettle();

      expect(
        find.text('1 file was already imported and was skipped'),
        findsOne,
      );
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Import Local file'), findsNothing);
      await letToastsGo(tester);
    });

    testWidgets('a file that cannot be read keeps the dialog for another '
        'one', (tester) async {
      answer = LocalImportResult(
        failed: [
          (
            path: '/comics/empty.zip',
            error: Exception('No images found in archive: empty.zip'),
            stack: StackTrace.empty,
          ),
        ],
      );
      await open(tester, picked: ['/comics/empty.zip']);

      await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('No images found in archive'), findsOne);
      expect(find.text('Import Local file'), findsOne);
      expect(find.byType(ShioriLoading), findsNothing);
      expect(
        tester
            .widget<ShioriButton>(find.widgetWithText(ShioriButton, 'Files'))
            .onPressed,
        isNotNull,
      );

      await tester.tap(find.widgetWithText(ShioriButton, 'Cancel'));
      await letToastsGo(tester);
    });

    testWidgets('some read and some not: the import stands, and the toast '
        'counts what it left out', (tester) async {
      answer = LocalImportResult(
        mangaIds: const [1],
        chapterCount: 1,
        failed: [
          (
            path: '/c/bad.zip',
            error: Exception('bad'),
            stack: StackTrace.empty,
          ),
        ],
      );
      await open(tester, picked: ['/c/[A] good.cbz', '/c/[B] bad.zip']);

      await pressFilesAndWait(tester);
      await tester.tap(find.text('2 separate series'));
      await tester.pumpAndSettle();

      expect(
        find.text('1 series imported\n1 file could not be imported'),
        findsOne,
      );
      expect(find.text('Import Local file'), findsNothing);
      await letToastsGo(tester);
    });

    testWidgets('adding chapters to a series says what was added and what '
        'it already had, with nothing to undo', (tester) async {
      final target = Manga(
        source: 'archive',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: '',
        lang: '',
        link: '',
        name: 'Target',
        status: Status.unknown,
        description: '',
        isLocalArchive: true,
        sourceId: null,
        itemType: ItemType.anime,
      );
      answer = const LocalImportResult(
        chapterCount: 2,
        skipped: ['/videos/Show 01.mkv'],
      );
      pick([
        '/videos/Show 01.mkv',
        '/videos/Show 02.mkv',
        '/videos/Show 03.mkv',
      ]);
      await tester.pumpWidget(host());

      unawaited(addLocalChapters(hostContext, target, splitChapters: true));
      await tester.pumpAndSettle();

      // Into the series, with no question about one series or several.
      expect(calls.single.into, same(target));
      expect(calls.single.paths, hasLength(3));
      expect(calls.single.onePerFile, isFalse);
      expect(find.text('3 files'), findsNothing);
      expect(
        find.text(
          '2 episodes added\n'
          '1 file was already imported and was skipped',
        ),
        findsOne,
      );
      expect(find.text('Undo'), findsNothing);
      await letToastsGo(tester);
    });

    testWidgets('adding chapters with nothing picked does nothing', (
      tester,
    ) async {
      pick([]);
      await tester.pumpWidget(host());

      unawaited(
        addLocalChapters(
          hostContext,
          Manga(
            source: 'archive',
            author: '',
            artist: '',
            genre: const [],
            imageUrl: '',
            lang: '',
            link: '',
            name: 'Target',
            status: Status.unknown,
            description: '',
            sourceId: null,
          ),
          splitChapters: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(calls, isEmpty);
      expect(find.byType(ShioriToastCard), findsNothing);
    });

    testWidgets('a phone has the files button only', (tester) async {
      await open(tester);

      expect(find.widgetWithText(ShioriButton, 'Files'), findsOne);
      expect(find.widgetWithText(ShioriButton, 'Folder'), findsNothing);
      expect(find.text('or a folder of images'), findsNothing);
    });

    testWidgets('Linux and Windows pick a folder of images with a button of '
        'its own', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      bool? askedForFolder;
      localImportPickerForTest = (itemType, {folder = false}) async {
        askedForFolder = folder;
        return ['/comics/My Gallery'];
      };
      await open(tester);

      expect(find.text('or a folder of images'), findsOne);
      await tester.tap(find.widgetWithText(ShioriButton, 'Folder'));
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;

      expect(askedForFolder, isTrue);
      expect(calls.single.paths, ['/comics/My Gallery']);
      expect(calls.single.onePerFile, isFalse);
    });

    testWidgets('macOS picks one in the files picker, and says so', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await open(tester);

      expect(find.text('or a folder of images'), findsOne);
      expect(find.widgetWithText(ShioriButton, 'Folder'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a folder is not offered for videos', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.pumpWidget(host());
      showImportLocalDialog(hostContext, ItemType.anime);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ShioriButton, 'Folder'), findsNothing);
      expect(find.text('or a folder of images'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
