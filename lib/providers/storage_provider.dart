// ignore_for_file: depend_on_referenced_packages
import 'dart:ffi' show IntPtr, sizeOf;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/backup_password_fallback.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/models/tracker_library_cache.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path/path.dart' as path;
import 'package:mangayomi/utils/platform_utils.dart';

@visibleForTesting
String? linuxDocumentsFallbackPath(Map<String, String> environment) {
  final home = environment['HOME']?.trim();
  return home == null || home.isEmpty ? null : home;
}

/// How large the database may grow, in MiB.
///
/// Isar stops at 1024 unless told otherwise, and a full database refuses
/// every write, the small ones too: reading progress, history and settings
/// silently stop being saved. A large local library gets there, because each
/// local series keeps its cover in its row. The size is only address space
/// set aside for the file's map, so it is raised where that is plentiful. A
/// 32-bit process and iOS may not have room for a larger map, which would
/// keep the database from opening at all: they keep Isar's own limit.
@visibleForTesting
int databaseMaxSizeMiB({required bool is64Bit, required bool isIOS}) =>
    is64Bit && !isIOS ? 8192 : Isar.defaultMaxSizeMiB;

class StorageProvider {
  static final StorageProvider _instance = StorageProvider._internal();
  StorageProvider._internal();
  factory StorageProvider() => _instance;

  /// `path_provider_linux` asks `xdg-user-dir` for Documents. Minimal desktop
  /// environments may not provide that executable, which must not prevent the
  /// database or downloads from initializing. Fall back to HOME on Linux.
  Future<Directory> _documentsDirectory() async {
    try {
      return await getApplicationDocumentsDirectory();
    } catch (_) {
      if (!Platform.isLinux) rethrow;
      final home = linuxDocumentsFallbackPath(Platform.environment);
      if (home == null) rethrow;
      return Directory(home);
    }
  }

  Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return true;
    return askPermission(Permission.manageExternalStorage);
  }

  Future<void> deleteBtDirectory() async {
    final btDir = Directory(await _btDirectoryPath());
    if (await btDir.exists()) await btDir.delete(recursive: true);
  }

  Future<void> deleteTmpDirectory() async {
    final tmpDir = Directory(await _tempDirectoryPath());
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  }

  Future<Directory?> getDefaultDirectory() async {
    Directory? directory;
    if (Platform.isAndroid) {
      directory = Directory("/storage/emulated/0/Mangayomi/");
    } else {
      final dir = await _documentsDirectory();
      // The documents dir in iOS is already named "Mangayomi".
      // Appending "Mangayomi" to the documents dir would create
      // unnecessarily nested Mangayomi/Mangayomi/ folder.
      if (Platform.isIOS) return dir;
      directory = Directory(path.join(dir.path, 'Mangayomi'));
    }
    return directory;
  }

  Future<Directory?> getMpvDirectory() async {
    final defaultDirectory = await getDefaultDirectory();
    String dbDir = path.join(defaultDirectory!.path, 'mpv');
    // Was a raw create() that threw a PathAccessException (permission denied) at
    // the user when playing on a fresh install with no all-files access.
    // createDirectorySafely requests the permission on failure (so the user is
    // asked at play time instead of hitting a cryptic error) and never throws;
    // return null if the dir still couldn't be made so playback proceeds with
    // mpv defaults instead of erroring. See #740.
    await createDirectorySafely(dbDir);
    final dir = Directory(dbDir);
    return await dir.exists() ? dir : null;
  }

  Future<Directory> getExtensionServerDirectory() async {
    final defaultDirectory = await getDefaultDirectory();
    if (defaultDirectory == null) {
      throw StateError('The app storage directory is unavailable');
    }
    String dbDir = path.join(defaultDirectory.path, 'extension_server');
    await Directory(dbDir).create(recursive: true);
    return Directory(dbDir);
  }

  Future<Directory?> getBtDirectory() async {
    final dbDir = await _btDirectoryPath();
    await createDirectorySafely(dbDir);
    return Directory(dbDir);
  }

  Future<String> _btDirectoryPath() async {
    final defaultDirectory = await getDefaultDirectory();
    return path.join(defaultDirectory!.path, 'torrents');
  }

  Future<Directory?> getTmpDirectory() async {
    final tmpPath = await _tempDirectoryPath();
    await createDirectorySafely(tmpPath);
    return Directory(tmpPath);
  }

  Future<Directory> getCacheDirectory(String? imageCacheFolderName) async {
    final cacheImagesDirectory = path.join(
      (await getApplicationCacheDirectory()).path,
      imageCacheFolderName ?? 'cacheimagecover',
    );
    return Directory(cacheImagesDirectory);
  }

  Future<Directory> createCacheDirectory(String? imageCacheFolderName) async {
    final cachePath = await getCacheDirectory(imageCacheFolderName);
    await createDirectorySafely(cachePath.path);
    return cachePath;
  }

  Future<String> _tempDirectoryPath() async {
    final defaultDirectory = await getDirectory();
    return path.join(defaultDirectory!.path, 'tmp');
  }

  Future<Directory?> getIosBackupDirectory() async {
    final defaultDirectory = await getDefaultDirectory();
    String dbDir = path.join(defaultDirectory!.path, 'backup');
    await createDirectorySafely(dbDir);
    return Directory(dbDir);
  }

  Future<Directory?> getDirectory({Settings? settings}) async {
    Directory? directory;
    String dPath = "";
    try {
      final setting = settings ?? settingsRepository.currentOrNull;
      dPath = setting?.downloadLocation ?? "";
    } catch (e) {
      if (kDebugMode) {
        debugPrint("Could not get downloadLocation from Isar settings: $e");
      }
    }
    if (Platform.isAndroid) {
      directory = Directory(
        dPath.isEmpty ? "/storage/emulated/0/Mangayomi/" : "$dPath/",
      );
    } else {
      final dir = await _documentsDirectory();
      final p = dPath.isEmpty ? dir.path : dPath;
      // The documents dir in iOS is already named "Mangayomi".
      // Appending "Mangayomi" to the documents dir would create
      // unnecessarily nested Mangayomi/Mangayomi/ folder.
      if (Platform.isIOS) return Directory(p);
      directory = Directory(path.join(p, 'Mangayomi'));
    }
    return directory;
  }

  Future<Directory?> getDownloadsTypeDirectory(
    ItemType itemType, {
    Settings? settings,
  }) async {
    final itemTypePath = itemType == ItemType.manga
        ? "Manga"
        : itemType == ItemType.anime
        ? "Anime"
        : "Novel";
    final dir = await getDirectory(settings: settings);
    if (dir == null) return null;
    return Directory(path.join(dir.path, 'downloads', itemTypePath));
  }

  Future<Directory?> getMangaMainDirectoryForManga(
    Manga manga, {
    Settings? settings,
  }) async {
    final source = manga.source;
    final lang = manga.lang;
    final name = manga.name;
    if (source == null || lang == null || name == null) return null;
    final typeDirectory = await getDownloadsTypeDirectory(
      manga.itemType,
      settings: settings,
    );
    if (typeDirectory == null) return null;
    return Directory(
      path.join(
        _sourceDirectory(typeDirectory.path, '$source (${lang.toUpperCase()})'),
        name.replaceForbiddenCharacters('_').asFolderName,
      ),
    );
  }

  Future<Directory?> getMangaMainDirectory(
    Chapter chapter, {
    Settings? settings,
  }) async {
    return getMangaMainDirectoryForManga(
      chapter.manga.value!,
      settings: settings,
    );
  }

  /// The folder of the source named [source] inside [typeDirectory].
  ///
  /// A source's name is used as it is: sanitising it now would move the
  /// folder of every source with a `:` or a `/` in its name and orphan what
  /// was downloaded from it. One that leads out of [typeDirectory] (`../x`,
  /// `/x`) is the exception, and only that one is sanitised.
  String _sourceDirectory(String typeDirectory, String source) {
    final directory = path.join(typeDirectory, source);
    return path.isWithin(typeDirectory, directory)
        ? directory
        : path.join(typeDirectory, source.replaceForbiddenCharacters('_'));
  }

  Future<Directory?> getMangaChapterDirectory(
    Chapter chapter, {
    Directory? mangaMainDirectory,
  }) async {
    final basedir = mangaMainDirectory ?? await getMangaMainDirectory(chapter);
    String scanlator = chapter.scanlator?.isNotEmpty ?? false
        ? "${chapter.scanlator!.replaceForbiddenCharacters('_')}_"
        : "";
    return Directory(
      path.join(
        basedir!.path,
        // Never the series folder itself or the one above it, which is what
        // a blank, "." or ".." name made it: this folder is deleted whole.
        (scanlator + chapter.name!.replaceForbiddenCharacters('_').trim())
            .asFolderName,
      ),
    );
  }

  Future<Directory?> getDatabaseDirectory() async {
    // On macOS, host the libmdbx / Isar database under Application Support
    // (app-private, not TCC-gated) instead of Documents. macOS denies
    // unsigned/sideloaded/dev builds access to ~/Documents when iCloud
    // "Desktop & Documents Folders" sync is enabled, surfacing as
    // `IsarError: Cannot open Environment: MdbxError (13): Permission denied`
    // and a black screen on launch. iOS keeps Documents so the DB remains
    // visible alongside backups via the Files app. Windows / Linux are
    // untouched — Documents is the conventional location there.
    final dir = Platform.isMacOS
        ? await getApplicationSupportDirectory()
        : await _documentsDirectory();
    String dbDir;
    if (Platform.isAndroid) return dir;
    if (Platform.isIOS) {
      // Put the database files inside /databases like on Windows, Linux
      // So they are not just in the app folders root dir
      dbDir = path.join(dir.path, 'databases');
    } else {
      dbDir = path.join(dir.path, 'Mangayomi', 'databases');
    }
    if (Platform.isMacOS) {
      await _migrateLegacyMacosDatabase(dbDir);
    }
    await createDirectorySafely(dbDir);
    return Directory(dbDir);
  }

  /// One-shot migration: if a pre-existing macOS user has their database
  /// under the legacy Documents path and the new Application Support path
  /// is empty, rename it across so library / history / progress are not
  /// silently reset. Subsequent launches skip this branch because the new
  /// path already exists.
  Future<void> _migrateLegacyMacosDatabase(String newDbDir) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final legacyDir = Directory(
        path.join(docs.path, 'Mangayomi', 'databases'),
      );
      if (!await legacyDir.exists()) return;
      final newDir = Directory(newDbDir);
      if (await newDir.exists()) {
        // Only migrate when the new location is empty — never overwrite.
        final entries = await newDir.list(followLinks: false).take(1).toList();
        if (entries.isNotEmpty) return;
      }
      await Directory(path.dirname(newDbDir)).create(recursive: true);
      await legacyDir.rename(newDbDir);
      if (kDebugMode) {
        debugPrint(
          '[storage] Migrated macOS DB from ${legacyDir.path} to $newDbDir',
        );
      }
    } catch (e) {
      // Migration is best-effort. Falling back to a fresh DB is preferable
      // to crashing on launch — the user can manually move the legacy
      // ~/Documents/Mangayomi/databases/ contents if needed.
      if (kDebugMode) {
        debugPrint('[storage] macOS DB migration skipped: $e');
      }
    }
  }

  Future<Directory?> getGalleryDirectory() async {
    String gPath;
    if (Platform.isAndroid) {
      gPath = "/storage/emulated/0/Pictures/Mangayomi/";
    } else {
      gPath = path.join((await getDirectory())!.path, 'Pictures');
    }
    await createDirectorySafely(gPath);
    return Directory(gPath);
  }

  Future<void> createDirectorySafely(String dirPath) async {
    final dir = Directory(dirPath);
    try {
      await dir.create(recursive: true);
    } catch (_) {
      if (await requestPermission()) {
        try {
          await dir.create(recursive: true);
        } catch (e) {
          if (kDebugMode) {
            debugPrint('Initial directory creation failed for $dirPath: $e');
          }
        }
      } else {
        if (kDebugMode) {
          debugPrint('Permission denied. Cannot create: $dirPath');
        }
      }
    }
  }

  /// Opens the database. [startupTasks] seeds a new database and marks every
  /// logged-in tracker as due a token refresh, which the launch then clears;
  /// a worker isolate opening the same database later passes false, or it
  /// would set that flag again mid-session with nothing left to clear it.
  Future<Isar> initDB(
    String? path, {
    bool inspector = false,
    bool startupTasks = true,
  }) async {
    Directory? dir;
    if (path == null) {
      dir = await getDatabaseDirectory();
    } else {
      dir = Directory(path);
    }

    final isar = await Isar.open(
      [
        MangaSchema,
        ChangedPartSchema,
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
        SyncPreferenceSchema,
        SourcePreferenceSchema,
        SourcePreferenceStringValueSchema,
        BackupPasswordFallbackSchema,
        TrackerLibraryCacheSchema,
      ],
      directory: dir!.path,
      name: "mangayomiDb",
      maxSizeMiB: databaseMaxSizeMiB(
        is64Bit: sizeOf<IntPtr>() == 8,
        isIOS: Platform.isIOS,
      ),
      inspector: inspector,
    );
    if (!startupTasks) return isar;
    // What only a new database gets, in one transaction. The default player
    // button used to be put back whenever there was none, so deleting every
    // button was undone at the next launch.
    Future<void> seedNewDatabase() async {
      final settings = await isar.settings.get(227);
      if (settings != null) return;
      await isar.writeTxn(() async {
        // TV defaults to dark on first run (a fresh library). Only the
        // initial Settings row is seeded, so switching to light later sticks.
        await isar.settings.put(Settings()..themeIsDark = isTv);
        await isar.customButtons.put(_defaultCustomButton());
      });
    }

    try {
      await seedNewDatabase();
    } catch (_) {
      if (await requestPermission()) {
        try {
          await seedNewDatabase();
        } catch (e) {
          if (kDebugMode) {
            debugPrint("Failed after retry with permission: $e");
          }
        }
      } else {
        if (kDebugMode) {
          debugPrint("Permission denied during Database init fallback.");
        }
      }
    }

    final prefs = await isar.trackPreferences
        .filter()
        .syncIdIsNotNull()
        .findAll();
    if (prefs.isNotEmpty) {
      await isar.writeTxn(
        () => isar.trackPreferences.putAll([
          for (final pref in prefs) pref..refreshing = true,
        ]),
      );
    }

    return isar;
  }

  CustomButton _defaultCustomButton() => CustomButton(
    title: "+85 s",
    codePress: """local intro_length = mp.get_property_native("user-data/current-anime/intro-length")
aniyomi.right_seek_by(intro_length)""",
    codeLongPress: """aniyomi.int_picker("Change intro length", "%ds", 0, 255, 1, "user-data/current-anime/intro-length")""",
    codeStartup: """function update_button(_, length)
  if length ~= nil then
    if length == 0 then
	  aniyomi.hide_button()
	  return
	else
	  aniyomi.show_button()
	end
    aniyomi.set_button_title("+" .. length .. " s")
  end
end

if \$isPrimary then
  mp.observe_property("user-data/current-anime/intro-length", "number", update_button)
end""",
    isFavourite: true,
    pos: 0,
  );
}

/// Whether [permission] is granted, asking for it when it is not.
///
/// A device without the screen that grants it throws when asked: Google TV
/// has none for all files access, and opening an episode crashed there
/// (#1069). That is recorded and answers no, as a refusal does.
Future<bool> askPermission(Permission permission) async {
  try {
    if (await permission.isGranted) return true;
    return (await permission.request()).isGranted;
  } catch (e, stack) {
    recordError(e, stack: stack, source: 'permission ${permission.toString()}');
    return false;
  }
}
