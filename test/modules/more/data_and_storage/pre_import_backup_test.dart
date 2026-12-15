// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/backup_password_fallback.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/pre_import_backup.dart';
import 'package:mangayomi/repositories/backup_password_repository.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// The one entry of the snapshot at [path], read with [password].
Map<String, dynamic> _read(String path, {String? password}) {
  final archive = ZipDecoder().decodeBytes(
    File(path).readAsBytesSync(),
    password: password,
  );
  final content = archive.files.first.content as List<int>;
  return jsonDecode(utf8.decode(content)) as Map<String, dynamic>;
}

void main() {
  late Directory directory;
  late PathProviderPlatform previousPaths;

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

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('pre_import_backup');
    previousPaths = PathProviderPlatform.instance;
    // getDefaultDirectory puts Mangayomi under the documents folder.
    PathProviderPlatform.instance = _Paths(directory.path);
    isar = await Isar.open(
      [
        MangaSchema,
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
        SourcePreferenceSchema,
        SourcePreferenceStringValueSchema,
        BackupPasswordFallbackSchema,
      ],
      directory: directory.path,
      name: 'pre_import_backup_${directory.path.hashCode}',
    );
    await isar.writeTxn(() async {
      await isar.settings.put(Settings());
      await isar.trackPreferences.put(
        TrackPreference(syncId: 2, username: 'reader', oAuth: 'token'),
      );
    });
  });

  tearDown(() async {
    PathProviderPlatform.instance = previousPaths;
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('the snapshot leaves the tracker logins out', () async {
    final path = await createLibrarySafetyBackup();

    final backup = _read(path);
    expect(backup.containsKey('trackPreferences'), isFalse);
    expect(jsonEncode(backup), isNot(contains('token')));
  });

  test('the snapshot leaves the sources\' login cookies out', () async {
    final settings = isar.settings.getSync(227)!
      ..cookiesList = [MCookie(host: 'example.org', cookie: 'session=secret')]
      ..themeIsDark = true;
    await isar.writeTxn(() => isar.settings.put(settings));

    final path = await createLibrarySafetyBackup();

    final backup = _read(path);
    expect(jsonEncode(backup), isNot(contains('session=secret')));
    // The rest of the settings are still there to roll back to.
    expect((backup['settings'] as List).single['themeIsDark'], isTrue);
  });

  test('with backup encryption on, the snapshot is encrypted', () async {
    final settings = isar.settings.getSync(227)!
      ..backupEncryptionEnabled = true;
    await isar.writeTxn(() => isar.settings.put(settings));
    await backupPasswordRepository.savePlaintextFallback('secret');

    final path = await createLibrarySafetyBackup();

    expect(() => _read(path), throwsA(anything));
    expect(_read(path, password: 'secret'), contains('manga'));
  });

  test('rolling back to a snapshot keeps the older ones', () async {
    Future<String> snapshot(String description, int createdAt) async {
      final path = await createLibrarySafetyBackup();
      await writeLastLibrarySnapshot(
        LibrarySafetySnapshot(
          backupPath: path,
          createdAt: createdAt,
          description: description,
        ),
      );
      return path;
    }

    final a = await snapshot('merge A', 1);
    final b = await snapshot('delete source B', 2);
    final c = await snapshot('merge C', 3);

    Future<List<String>> left() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final snapshots = await container.read(
        lastLibrarySnapshotProvider.future,
      );
      return snapshots.map((s) => s.description).toList();
    }

    // The newest rolled back: the two before it can still be.
    await discardLibrarySnapshotsFrom(c);
    expect(await left(), ['delete source B', 'merge A']);
    expect(File(c).existsSync(), isFalse);

    // An older one rolled back takes the newer ones with it.
    await snapshot('merge C again', 4);
    await discardLibrarySnapshotsFrom(b);
    expect(await left(), ['merge A']);
    expect(File(a).existsSync(), isTrue);
    expect(File(b).existsSync(), isFalse);
  });
}
