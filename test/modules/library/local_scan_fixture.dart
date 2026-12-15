// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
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
import 'package:mangayomi/modules/library/providers/local_scan_report.dart';
import 'package:mangayomi/providers/storage_provider.dart';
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

/// A 16x16 PNG.
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAI0lEQVR4nGP8//8/AymAiSTVDKMaiANMRKqDg1ENxACSQwkAVW0DHeN02ZEAAAAASUVORK5CYII=',
);

/// A .cbz holding [pages], each the same small PNG.
List<int> cbz(List<String> pages) {
  final archive = Archive();
  for (final page in pages) {
    archive.addFile(ArchiveFile.bytes(page, png));
  }
  return ZipEncoder().encodeBytes(archive);
}

Future<void> initIsarCoreForTest() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final overrides = HttpOverrides.current;
  HttpOverrides.global = null;
  try {
    await Isar.initializeIsarCore(download: true);
  } finally {
    HttpOverrides.global = overrides;
  }
}

/// The scanner reports its read errors in toasts, which need a host.
Future<void> pumpToastHost(WidgetTester tester) => tester.pumpWidget(
  MaterialApp(
    builder: BotToastInit(),
    home: const Scaffold(body: SizedBox.expand()),
  ),
);

Future<void> clearToasts(WidgetTester tester) async {
  BotToast.cleanAll();
  await tester.pumpAndSettle();
}

/// A temporary documents directory holding the default `local` folder, and
/// the database a scan of it writes to. The twin of the fixture in
/// local_scan_test.dart, which also hands back the scan's report.
class LocalScanFixture {
  LocalScanFixture._(this.localPath, this.container);

  final String localPath;
  final ProviderContainer container;

  static Future<LocalScanFixture> open({
    List<LocalFolder> folders = const [],
    void Function(Settings settings)? configure,
    bool fullDatabase = false,
  }) async {
    final directory = await Directory.systemTemp.createTemp('local-scan-');
    addTearDown(() => directory.delete(recursive: true));
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    addTearDown(() => PathProviderPlatform.instance = previousPaths);
    // Every collection, for a widget test of what removes a series along
    // with its history; the collections a scan reads or wipes otherwise.
    isar = fullDatabase
        ? await StorageProvider().initDB(directory.path)
        : await Isar.open(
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
    // when the directory goes. Queued writes are let through before, except
    // those of a widget test ([fullDatabase]): made on its fake clock, they
    // leave the queue on a future no tear down can wait for.
    addTearDown(() async {
      if (!fullDatabase) await dbWriteQueue.run(() {});
      await isar.close(deleteFromDisk: true);
    });
    final settings = Settings()..namedLocalFolders = folders;
    configure?.call(settings);
    isar.writeTxnSync(() => isar.settings.putSync(settings));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final localPath = p.join(directory.path, 'Mangayomi', 'local');
    await Directory(localPath).create(recursive: true);
    return LocalScanFixture._(localPath, container);
  }

  /// Writes [bytes] to [path], relative to the `local` folder or to [root].
  Future<File> file(String path, List<int> bytes, {String? root}) async {
    final file = File(p.join(root ?? localPath, path));
    await file.parent.create(recursive: true);
    return file.writeAsBytes(bytes, flush: true);
  }

  /// Scans again and hands back what the scan reported. Invalidated first:
  /// a scan that has ended is only disposed of a moment later, and until
  /// then reading it hands back the ended one.
  Future<LocalScanReport> run() async {
    container.invalidate(scanLocalLibraryProvider);
    await container.read(scanLocalLibraryProvider.future);
    return container.read(localScanStateProvider).last!;
  }

  List<Manga> get mangas => isar.mangas.where().findAllSync();

  Manga manga(String link) =>
      isar.mangas.filter().linkEqualTo(link).findFirstSync()!;

  List<Chapter> chapters(String mangaLink) =>
      isar.chapters.filter().mangaIdEqualTo(manga(mangaLink).id).findAllSync();

  List<String?> chapterPaths(String mangaLink) =>
      chapters(mangaLink).map((chapter) => chapter.archivePath).toList()
        ..sort();
}
