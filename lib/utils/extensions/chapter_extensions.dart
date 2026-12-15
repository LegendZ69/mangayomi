import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/modules/manga/detail/providers/export_metadata.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/providers/track_state_providers.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/router/push_router.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/download_manager/download_isolate_pool.dart';
import 'package:mangayomi/services/download_manager/m3u8/m3u8_downloader.dart';
import 'package:mangayomi/services/download_manager/m_downloader.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:path/path.dart' as p;

const _osMetadataFiles = <String>{'.ds_store', 'thumbs.db', 'desktop.ini'};

/// Whether [entity] is an OS file-manager metadata file (`.DS_Store`,
/// `Thumbs.db`, `desktop.ini`) rather than user or download content.
@visibleForTesting
bool isOsMetadataFile(FileSystemEntity entity) {
  if (FileSystemEntity.typeSync(entity.path, followLinks: false) !=
      FileSystemEntityType.file) {
    return false;
  }
  return _osMetadataFiles.contains(p.basename(entity.path).toLowerCase());
}

/// Whether [entity] is a sidecar file Mangayomi writes into a downloaded
/// series folder (`metadata.json`, `cover.<ext>`, `.cover-from-page`) or OS
/// file-manager metadata.
///
/// Only regular files match: a chapter folder literally named `metadata.json`
/// or `cover.jpg` is a directory and is never treated as a sidecar.
@visibleForTesting
bool isDownloadSeriesSidecarFile(FileSystemEntity entity) {
  if (FileSystemEntity.typeSync(entity.path, followLinks: false) !=
      FileSystemEntityType.file) {
    return false;
  }
  final name = p.basename(entity.path).toLowerCase();
  if (name == 'metadata.json' ||
      name == pageCoverMarker ||
      _osMetadataFiles.contains(name)) {
    return true;
  }
  return knownPageImageExtensions.any((ext) => name == 'cover$ext');
}

/// Removes [directory] if it contains nothing except OS metadata files
/// (`.DS_Store`, `Thumbs.db`, `desktop.ini`), deleting those files first and
/// removing [directory] non-recursively so concurrent additions are never lost.
bool deleteDirectoryIfEmptyOrOsJunk(Directory directory) {
  try {
    if (!directory.existsSync()) return false;
    final entries = directory.listSync(followLinks: false);
    if (!entries.every(isOsMetadataFile)) return false;
    for (final entry in entries) {
      entry.deleteSync();
    }
    directory.deleteSync();
    return true;
  } catch (_) {
    return false;
  }
}

/// Removes [seriesDirectory] when no downloaded chapters or other files remain
/// inside it — only Mangayomi's generated sidecar files (`metadata.json`,
/// `cover.<ext>`, `.cover-from-page`) and OS metadata.
///
/// When [stopAtDirectory] is given (the media type root `downloads/Manga`,
/// `downloads/Anime`, or `downloads/Novel`), [seriesDirectory] must lie
/// strictly inside it, and any empty ancestor source folders strictly inside
/// [stopAtDirectory] are pruned as well. Any directory listed in
/// [keepDirectories] (such as a user-configured local folder root) is never
/// removed.
@visibleForTesting
bool pruneEmptyDownloadSeriesDirectory(
  Directory seriesDirectory, {
  Directory? stopAtDirectory,
  Iterable<String> keepDirectories = const [],
}) {
  bool isKept(String dirPath) =>
      keepDirectories.any((kept) => kept.isNotEmpty && p.equals(dirPath, kept));

  try {
    if (!seriesDirectory.existsSync()) return false;
    if (stopAtDirectory != null &&
        !p.isWithin(stopAtDirectory.path, seriesDirectory.path)) {
      return false;
    }
    if (isKept(seriesDirectory.path)) return false;

    final entries = seriesDirectory.listSync(followLinks: false);
    if (!entries.every(isDownloadSeriesSidecarFile)) return false;

    for (final entry in entries) {
      entry.deleteSync();
    }
    // Non-recursive: if another download created a file concurrently, this
    // throws and leaves it intact rather than wiping it.
    seriesDirectory.deleteSync();

    if (stopAtDirectory != null) {
      var parent = seriesDirectory.parent;
      while (p.isWithin(stopAtDirectory.path, parent.path) &&
          !isKept(parent.path)) {
        if (!deleteDirectoryIfEmptyOrOsJunk(parent)) break;
        parent = parent.parent;
      }
    }
    return true;
  } catch (_) {
    return false;
  }
}

bool _hasOtherScheduledDownload(Manga? manga, int? excludingChapterId) {
  final active = scheduledDownloads.value;
  if (active.isEmpty) return false;
  final mangaId = manga?.id;
  if (mangaId == null) return false;
  for (final otherId in active) {
    if (otherId == excludingChapterId) continue;
    try {
      final other = chapterRepository.findByIdSync(otherId);
      if (other?.mangaId == mangaId) return true;
    } catch (_) {
      // Chapter schema may not be open in minimal unit tests.
    }
  }
  return false;
}

/// Removes [manga]'s download directory if no chapters or user files remain in
/// it (only generated metadata/cover sidecar files or nothing at all), along
/// with any now-empty parent source folder under `downloads/<ItemType>/`.
///
/// Never touches local archives, directories that still contain chapters or
/// other files, or a series with another chapter currently downloading.
Future<bool> cleanupEmptyDownloadDirectoryForManga(
  Manga manga, {
  int? excludingChapterId,
  Settings? settings,
}) async {
  if (manga.isLocalArchive ?? false) return false;
  if (_hasOtherScheduledDownload(manga, excludingChapterId)) return false;
  try {
    final resolvedSettings =
        settings ?? settingsRepository.currentIfReady ?? Settings();
    final storageProvider = StorageProvider();
    final seriesDir = await storageProvider.getMangaMainDirectoryForManga(
      manga,
      settings: resolvedSettings,
    );
    if (seriesDir == null || !seriesDir.existsSync()) return false;
    final typeDir = await storageProvider.getDownloadsTypeDirectory(
      manga.itemType,
      settings: resolvedSettings,
    );
    var keepDirectories = const <String>[];
    try {
      final folders = await getAllLocalFolders(settings: resolvedSettings);
      keepDirectories = [
        for (final folder in folders)
          if (folder.path != null && folder.path!.trim().isNotEmpty)
            folder.path!.trim(),
      ];
    } catch (_) {
      // Local folder lookup is best-effort.
    }
    return pruneEmptyDownloadSeriesDirectory(
      seriesDir,
      stopAtDirectory: typeDir,
      keepDirectories: keepDirectories,
    );
  } catch (_) {
    return false;
  }
}

extension ChapterExtension on Chapter {
  Future<void> pushToReaderView(
    BuildContext context, {
    bool ignoreIsRead = false,
  }) async {
    await pushMangaReaderView(
      context: context,
      chapter: ignoreIsRead ? this : chapterToOpen(),
    );
  }

  /// The chapter that opening this one opens: itself while it is unread,
  /// else the first unread chapter after it in reading order.
  ///
  /// The list is asked for with this chapter as the current one, so that of
  /// its number this copy is the one kept, whichever scanlator's it is.
  /// Nothing unread after it (the last chapter, all read, or hidden by the
  /// filters): this one again rather than nothing.
  Chapter chapterToOpen() {
    if (!(isRead ?? false)) return this;
    final list = manga.value!.getChapterListForReading(current: this);
    final index = list.indexWhere((c) => c.id == id);
    if (index < 0) return this;
    return list
            .skip(index + 1)
            .where((c) => !(c.isRead ?? false))
            .firstOrNull ??
        this;
  }

  void cancelDownloads(int? downloadId) {
    // Cancel via the Isolate pool (new system)
    DownloadIsolatePool.instance.cancelTask('$id');
    DownloadIsolatePool.instance.cancelTask('m3u8_$id');

    // Clean the map for compatibility
    isolateChapsSendPorts.remove('$id');

    final deleted = downloadRepository.deleteAll([id!, ?downloadId]);
    // An episode's HLS segments are kept for a retry to resume from. Once its
    // download is cancelled nothing will, and they may be gigabytes.
    unawaited(
      deleted.then((_) => _deleteHlsTempDirectories().catchError((_) {})),
    );
  }

  Future<void> _deleteHlsTempDirectories() async {
    if (manga.value == null && manga.isAttached && !manga.isLoaded) {
      manga.loadSync();
    }
    if (manga.value?.itemType != ItemType.anime) return;
    final seriesDirectory = await StorageProvider().getMangaMainDirectory(this);
    // Not once it is downloading again: they are its segments then.
    if (seriesDirectory == null || downloadRepository.getById(id!) != null) {
      return;
    }
    deleteM3u8TempDirectories(seriesDirectory.path, id);
    await cleanupEmptyDownloadDirectoryForManga(
      manga.value!,
      excludingChapterId: id,
    );
  }

  Future<void> deleteDownloadedFiles() async {
    final download = downloadRepository.getById(id!);
    if (download == null) return;
    if (manga.value == null && manga.isAttached && !manga.isLoaded) {
      manga.loadSync();
    }
    final series = manga.value;
    if (series == null) return;

    final storageProvider = StorageProvider();
    final chapterName = name!.replaceForbiddenCharacters(' ');
    final isAnime = series.itemType == ItemType.anime;

    final mangaDirList = <Directory>[];
    final defaultMangaDir = await storageProvider.getMangaMainDirectory(this);
    if (defaultMangaDir != null) mangaDirList.add(defaultMangaDir);

    // The local folders only for a finished download, which 0.8.6 and 0.8.7
    // may have put there: one still in flight is in the downloads folder.
    final folders = (download.isDownload ?? false)
        ? await getAllLocalFolders()
        : const <LocalFolder>[];
    final localFolderRoots = <String>[
      for (final folder in folders)
        if (folder.path != null && folder.path!.trim().isNotEmpty)
          folder.path!.trim(),
    ];
    for (final folderPath in localFolderRoots) {
      mangaDirList.add(
        Directory(
          p.join(
            folderPath,
            series.name!.replaceForbiddenCharacters('_').asFolderName,
          ),
        ),
      );
    }

    Directory? deletedFromLegacyDir;
    for (final mangaDir in mangaDirList) {
      final chapterDir = await storageProvider.getMangaChapterDirectory(
        this,
        mangaMainDirectory: mangaDir,
      );

      var found = false;
      for (final entity in [
        File(p.join(mangaDir.path, "$name.cbz")),
        File(p.join(mangaDir.path, "$chapterName.cbz")),
        File(p.join(mangaDir.path, "$chapterName.mp4")),
        File(p.join(mangaDir.path, "$name.html")),
        File(p.join(mangaDir.path, "$chapterName.html")),
        File(p.join(chapterDir!.path, "$chapterName.html")),
        chapterDir,
        // An episode's subtitles: where the downloader writes them, and
        // where the player and the subtitle search look. Only for an
        // episode, as a manga chapter may well be called "<name>_subtitles".
        if (isAnime) ...[
          Directory(p.join(mangaDir.path, "${chapterName}_subtitles")),
          Directory("${chapterDir.path}_subtitles"),
        ],
      ]) {
        // The raw chapter name is part of some of these paths, and a name
        // with "../" in it must not reach a file of another series.
        if (!p.isWithin(mangaDir.path, entity.path)) continue;
        try {
          if (entity.existsSync()) {
            // Found even if it cannot be deleted (a file in use): the local
            // folders are still not the download's.
            found = true;
            entity.deleteSync(recursive: true);
          }
        } catch (_) {}
      }
      // The download is in one place only. A local folder further down the
      // list holds the user's own files, which may carry the same names.
      if (found) {
        if (mangaDir != defaultMangaDir) deletedFromLegacyDir = mangaDir;
        break;
      }
    }

    cancelDownloads(download.id);
    // What an unfinished episode left in the downloads folder, at once
    // rather than after cancelDownloads gets to it.
    if (isAnime && defaultMangaDir != null) {
      deleteM3u8TempDirectories(defaultMangaDir.path, id);
    }
    if (deletedFromLegacyDir != null &&
        !localFolderRoots.any(
          (root) => p.equals(deletedFromLegacyDir!.path, root),
        )) {
      deleteDirectoryIfEmptyOrOsJunk(deletedFromLegacyDir);
    }
    await cleanupEmptyDownloadDirectoryForManga(series, excludingChapterId: id);
  }

  void updateTrackChapterRead(dynamic ref) {
    if (!(ref is WidgetRef || ref is Ref)) return;
    final updateProgressAfterReading = ref.read(
      updateProgressAfterReadingStateProvider,
    );
    if (!updateProgressAfterReading) return;
    final manga = this.manga.value!;
    final chapterNumber = ChapterRecognition().parseEpisodeNumber(
      manga.name!,
      name!,
    );

    final tracks = trackRepository.getAllByMangaIdItemType(
      manga.id!,
      manga.itemType,
    );

    for (var track in tracks) {
      final service = trackRepository.findPreferenceBySyncId(track.syncId);
      if (!(service == null || chapterNumber <= (track.lastChapterRead ?? 0))) {
        if (track.status != TrackStatus.completed) {
          final isFirstRead = (track.lastChapterRead ?? 0) == 0;
          track.lastChapterRead = chapterNumber;
          if (track.lastChapterRead == track.totalChapter &&
              (track.totalChapter ?? 0) > 0) {
            track.status = TrackStatus.completed;
            track.finishedReadingDate = DateTime.now().millisecondsSinceEpoch;
          } else {
            track.status = trackStatusWhileReading(track, manga.itemType);
            if (isFirstRead) {
              track.startedReadingDate = DateTime.now().millisecondsSinceEpoch;
            }
          }
        }
        // Not on this ref: the reader or player it may belong to can close
        // before the tracker answers.
        ref.read(trackerSyncProvider.notifier).update(track, manga.itemType);
      }
    }
  }
}

/// The status [track] takes when a chapter or episode before its last one
/// is read: in progress, unless it is being read or watched again. Reading
/// or watching follows the side the tracker is sent it on ([tracksAsManga]):
/// a novel is read, unless it was linked on an anime side.
TrackStatus trackStatusWhileReading(Track track, ItemType itemType) {
  if (track.status == TrackStatus.reReading ||
      track.status == TrackStatus.reWatching) {
    return track.status;
  }
  return tracksAsManga(itemType, track.syncId, linked: track)
      ? TrackStatus.reading
      : TrackStatus.watching;
}
