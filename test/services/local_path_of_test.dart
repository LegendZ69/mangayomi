// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../modules/library/local_scan_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

Manga _manga({
  required int id,
  required String source,
  String link = '',
  String lang = 'en',
}) => Manga(
  id: id,
  source: source,
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: lang,
  link: link,
  name: '[Circle] Series $id',
  status: Status.ongoing,
  description: '',
  sourceId: null,
  itemType: ItemType.manga,
  isLocalArchive: source == 'local' || source == 'archive',
);

void main() {
  setUpAll(initIsarCoreForTest);

  late Directory directory;
  late Directory shelf;

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('local_path_of');
    PathProviderPlatform.instance = _Paths(directory.path);
    shelf = Directory(p.join(directory.path, 'Shelf'))..createSync();
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        DownloadSchema,
        SettingsSchema,
        SourceSchema,
      ],
      directory: directory.path,
      name: 'local_path_of_${directory.path.hashCode}',
    );
    // A local folder of the user's own, named "Shelf".
    isar.writeTxnSync(
      () => isar.settings.putSync(
        Settings()
          ..namedLocalFolders = [LocalFolder(name: 'Shelf', path: shelf.path)],
      ),
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    directory.deleteSync(recursive: true);
  });

  test('a series from a local folder is its folder there', () async {
    final folder = Directory(p.join(shelf.path, '[Circle] Series 1'))
      ..createSync();
    final manga = _manga(
      id: 1,
      source: 'local',
      link: 'Shelf/[Circle] Series 1',
      lang: '',
    );
    expect(await localPathOf(manga), folder.path);

    folder.deleteSync();
    expect(await localPathOf(manga), isNull, reason: 'no longer on disk');
  });

  test('an imported series is the file of its first chapter', () async {
    final file = File(p.join(directory.path, 'Picked', 'Series 2.cbz'))
      ..createSync(recursive: true);
    isar.writeTxnSync(
      () => isar.chapters.putAllSync([
        Chapter(id: 20, mangaId: 2, name: 'No file', archivePath: ''),
        Chapter(id: 21, mangaId: 2, name: 'Ch. 1', archivePath: file.path),
      ]),
    );
    expect(
      await localPathOf(_manga(id: 2, source: 'archive', lang: '')),
      file.path,
    );
  });

  test('another series is its downloads folder, once there is one', () async {
    final manga = _manga(id: 3, source: 'Source');
    expect(await localPathOf(manga), isNull, reason: 'nothing downloaded');

    final downloads = (await StorageProvider().getMangaMainDirectory(
      Chapter(mangaId: 3, name: 'Ch. 1')..manga.value = manga,
    ))!..createSync(recursive: true);
    expect(await localPathOf(manga), downloads.path);
  });
}
