import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/backup.dart';

/// A cover is a byte list, which JSON spells out number by number. Encoding
/// and zipping a library of covered series on the app's own isolate froze it
/// for seconds at every automatic backup and before every merge.
void main() {
  late Directory directory;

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
    directory = Directory.systemTemp.createTempSync('backup_write');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema],
      directory: directory.path,
      name: 'backup_write_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('a library with large covers is backed up without stalling the app, '
      'and comes out whole', () async {
    // Four series with a large cover each, as a local library has: one cover
    // of this whole size would be past what Isar stores in a row.
    final cover = Uint8List.fromList(
      List.generate(4 * 1024 * 1024, (i) => i * 31 % 251),
    );
    isar.writeTxnSync(
      () => isar.mangas.putAllSync([
        for (var i = 0; i < 4; i++)
          Manga(
            source: 'local',
            author: '',
            artist: '',
            genre: const [],
            imageUrl: '',
            lang: '',
            link: 'Local/Covered $i',
            name: 'Covered $i',
            status: Status.unknown,
            description: '',
            sourceId: null,
            favorite: true,
            isLocalArchive: true,
            customCoverImage: cover,
          ),
      ]),
    );

    // The longest the event loop went without a turn while the backup ran:
    // what a user sees as a frozen screen.
    var longest = Duration.zero;
    final clock = Stopwatch()..start();
    var last = clock.elapsed;
    final ticker = Timer.periodic(const Duration(milliseconds: 1), (_) {
      final now = clock.elapsed;
      if (now - last > longest) longest = now - last;
      last = now;
    });
    final String path;
    try {
      path = await writeMangayomiBackupZip(
        list: const [0],
        directory: directory.path,
        encrypt: false,
      );
    } finally {
      ticker.cancel();
    }

    expect(longest, lessThan(const Duration(milliseconds: 200)));
    // Nothing but the zip is left in the folder: the unzipped copy is gone.
    expect(
      directory.listSync().whereType<File>().map((f) => f.path),
      isNot(contains(endsWith('.backup.db'))),
    );
    final archive = ZipDecoder().decodeBytes(await File(path).readAsBytes());
    final data = jsonDecode(
      utf8.decode(archive.files.single.content as List<int>),
    ) as Map<String, dynamic>;
    final mangas = [
      for (final json in data['manga'] as List)
        Manga.fromJson(json as Map<String, dynamic>),
    ];
    expect(mangas, hasLength(4));
    for (final manga in mangas) {
      expect(manga.customCoverImage, cover);
    }
  });

  test('a zip that cannot be written leaves no unzipped copy behind', () async {
    // The unzipped copy holds the whole library and the backup password. A
    // zip step that failed (a full disk, a folder that went away) left it in
    // the backup folder.
    final json = '${directory.path}/mangayomi_test.backup.db';
    // A folder where the zip should go: creating the zip fails.
    final zip = Directory('${directory.path}/mangayomi_test.backup')
      ..createSync();

    await expectLater(
      writeBackupZipInBackground(
        {'version': '2', 'backupEncryptionPassword': 'secret'},
        json,
        zip.path,
        6,
        'secret',
      ),
      throwsA(anything),
    );

    expect(File(json).existsSync(), isFalse);
    // Not the zip's to remove: it was never created.
    expect(zip.existsSync(), isTrue);
  });
}
