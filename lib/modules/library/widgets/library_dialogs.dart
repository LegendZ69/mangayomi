import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/file_scanner.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/modules/library/providers/local_file_classifier.dart';
import 'package:mangayomi/modules/library/providers/local_import_utils.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/manga/download/providers/download_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/services/download_manager/next_downloads.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:path/path.dart' as p;

/// Shows a dialog for deleting selected manga from library and/or device.
void showDeleteMangaDialog({
  required BuildContext context,
  required WidgetRef ref,
  required ItemType itemType,
}) {
  bool deleteFromLib = false;
  bool deleteDownloads = false;
  // True while the removal runs. It writes to the database and deletes files
  // entry by entry, which takes a while on a large selection; left
  // interactive, a second press of Remove ran it all again and popped
  // whatever route was under the dialog, and Cancel closed the dialog under a
  // removal that carried on and then could not clear the selection.
  bool busy = false;
  showDialog(
    context: context,
    builder: (context) {
      return Consumer(
        builder: (context, ref, child) {
          final mangaIdsList = ref.watch(mangasListStateProvider);
          final l10n = l10nLocalizations(context)!;
          final List<Manga> mangasList = [];
          for (var id in mangaIdsList) {
            mangasList.add(mangaRepository.getById(id));
          }
          return StatefulBuilder(
            builder: (context, setState) {
              final anything = deleteFromLib || deleteDownloads;
              return PopScope(
                // A removal in progress finishes before the dialog goes.
                canPop: !busy,
                child: ShioriDialog(
                  title: '${l10n.remove} · ${mangasList.length}',
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ShioriSwitchRow(
                        title: l10n.from_library,
                        value: deleteFromLib,
                        onChanged: busy
                            ? null
                            : (v) => setState(() => deleteFromLib = v),
                      ),
                      ShioriSwitchRow(
                        title: itemType != ItemType.anime
                            ? l10n.downloaded_chapters
                            : l10n.downloaded_episodes,
                        subtitle:
                            deleteDownloads &&
                                mangasList.any((m) => m.isLocalArchive ?? false)
                            ? 'Also deletes matching Better Koharu projects'
                            : null,
                        value: deleteDownloads,
                        onChanged: busy
                            ? null
                            : (v) => setState(() => deleteDownloads = v),
                      ),
                    ],
                  ),
                  actions: [
                    ShioriButton.quiet(
                      label: l10n.cancel,
                      onPressed: busy ? null : () => Navigator.pop(context),
                    ),
                    if (busy)
                      const Padding(
                        padding: EdgeInsets.all(ShioriSpace.s8),
                        child: ShioriLoading.inline(),
                      )
                    else
                      ShioriButton(
                        label: l10n.remove,
                        destructive: true,
                        onPressed: !anything
                            ? null
                            : () async {
                                // Two presses can land before the rebuild
                                // that takes the button away.
                                if (busy) return;
                                setState(() => busy = true);
                                // Taken before the first await: this
                                // Consumer's ref throws once the dialog's
                                // route is gone, and the selection has to be
                                // cleared whatever became of the dialog.
                                final container = ProviderScope.containerOf(
                                  context,
                                  listen: false,
                                );
                                try {
                                  final lockedKoharuNames = <String>[];
                                  // Downloaded Chapters first: for local archives,
                                  // deleteImport reads manga.chapters before
                                  // removeFromLibrary wipes the Isar records.
                                  if (deleteDownloads) {
                                    for (var manga in mangasList) {
                                      if (manga.isLocalArchive ?? false) {
                                        // For local archives the archive file IS the chapter — there is
                                        // nothing to re-download. So we delete the physical files and
                                        // remove all Isar records, mirroring a full library removal.
                                        final mangaDirectory =
                                            await deleteImport(manga, "");
                                        final koharuRes =
                                            await deleteMatchingKoharuProjectForLocalManga(
                                              container: container,
                                              manga: manga,
                                            );
                                        if (koharuRes.koharuWasLocked) {
                                          lockedKoharuNames.add(
                                            manga.name ?? 'Local manga',
                                          );
                                        }
                                        await mangaRepository.removeFromLibrary(
                                          manga,
                                        );
                                        if (mangaDirectory.isNotEmpty) {
                                          deleteDirectoryIfEmptyOrOsJunk(
                                            Directory(mangaDirectory),
                                          );
                                        }
                                      } else {
                                        // Regular manga: delete downloaded files and their download
                                        // records, but leave the manga and chapter metadata intact so
                                        // the user can re-download later.
                                        await _deleteDownload(manga);
                                      }
                                    }
                                  }
                                  // From Library
                                  if (deleteFromLib) {
                                    for (var manga in mangasList) {
                                      if (deleteDownloads &&
                                          (manga.isLocalArchive ?? false)) {
                                        continue;
                                      }
                                      await mangaRepository.removeFromLibrary(
                                        manga,
                                      );
                                      if (!deleteDownloads) {
                                        unawaited(
                                          cleanupEmptyDownloadDirectoryForManga(
                                            manga,
                                          ),
                                        );
                                      }
                                    }
                                  }
                                  // On a phone an imported file is a copy
                                  // the app keeps: with its series gone
                                  // nothing shows it any more. Only a local
                                  // series holds one, and the sweep reads
                                  // every chapter of the library.
                                  if (mangasList.any(
                                    (manga) => manga.isLocalArchive ?? false,
                                  )) {
                                    await sweepImportedCopies();
                                  }
                                  if (lockedKoharuNames.isNotEmpty) {
                                    final names = lockedKoharuNames.join(', ');
                                    botToast(
                                      'Local files deleted, but matching Better Koharu project is currently open ($names). Close it in Koharu to delete.',
                                      tone: ShioriToastTone.warning,
                                      second: 5,
                                    );
                                  }
                                } finally {
                                  // Also when a step above threw: some of the
                                  // selection may be gone by then, and ids of
                                  // removed entries must not stay selected.
                                  container
                                      .read(mangasListStateProvider.notifier)
                                      .clear();
                                  container
                                      .read(isLongPressedStateProvider.notifier)
                                      .update(false);
                                  if (context.mounted) {
                                    Navigator.pop(context);
                                  }
                                }
                              },
                      ),
                  ],
                ),
              );
            },
          );
        },
      );
    },
  );
}

/// Above this many chapters the selection bar's Download asks first: a slip
/// on a selection of long series would otherwise fill the queue.
const queueConfirmThreshold = 50;

/// True while [downloadUnreadOfSelection] runs, so a second tap does not
/// count the same chapters again before the first has queued them.
bool _queueingSelection = false;

/// Queues the unread chapters of the selected series that are neither
/// downloaded nor queued yet, in reading order and through each series' own
/// chapter filters (a hidden scanlator stays out). Local series have nothing
/// to download and are left out. Then the selection closes.
Future<void> downloadUnreadOfSelection({
  required BuildContext context,
  required WidgetRef ref,
}) async {
  if (_queueingSelection) return;
  _queueingSelection = true;
  try {
    // Taken before the first await: the selection is cleared whatever became
    // of the screen by the time the queue is written.
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = l10nLocalizations(context)!;
    final series = [
      for (final id in ref.read(mangasListStateProvider))
        if (mangaRepository.findById(id) case final manga?)
          if (!(manga.isLocalArchive ?? false)) manga,
    ];
    final chapters = selectUnreadDownloads(
      series.map((manga) => manga.getFilteredChapters()),
      downloads: downloadRepository.getAll(),
    );
    if (chapters.isEmpty) {
      botToast(l10n.nothing_to_download, second: 3);
      return;
    }
    if (chapters.length > queueConfirmThreshold) {
      final confirmed = await showShioriConfirm(
        context,
        title: l10n.queue_chapters_confirm_title(chapters.length),
        message: l10n.queue_chapters_confirm_message(
          chapters.map((chapter) => chapter.mangaId).toSet().length,
        ),
        confirmLabel: l10n.download,
        cancelLabel: l10n.cancel,
      );
      if (!confirmed) return;
    }
    // As the Updates tab's Download all does; the shared download gate
    // paces the queue, and the Wi-Fi only rule applies as each one starts.
    for (final chapter in chapters) {
      await downloadRepository.enqueue(chapter);
    }
    container.invalidate(processDownloadsProvider());
    container.read(processDownloadsProvider());
    botToast(
      l10n.n_chapters_queued(chapters.length),
      second: 3,
      tone: ShioriToastTone.success,
    );
    container.read(mangasListStateProvider.notifier).clear();
    container.read(isLongPressedStateProvider.notifier).update(false);
  } finally {
    _queueingSelection = false;
  }
}

/// Deletes the physical archive files (zip/cbz/mp4/epub) for a local-archive
/// manga from disk. Returns the parent directory path so the caller can clean
/// up the now-empty folder afterwards.
Future<String> deleteImport(Manga manga, String mangaDirectory) async {
  final localFolders = await getAllLocalFolders();
  final seriesPath = localVirtualPathFromStoredPath(manga.link, localFolders);
  var aboveIsLocalFolder = false;
  for (var chapter in manga.chapters) {
    final path = chapter.archivePath;
    if (path == null) continue;
    final resolvedPath = await resolveLocalArchivePath(path);
    final virtualPath = localVirtualPathFromStoredPath(path, localFolders);
    final isDirectory =
        FileSystemEntity.typeSync(resolvedPath) ==
        FileSystemEntityType.directory;
    final inLocalFolder = localFolders.any(
      (f) => f.name == virtualPath.split('/').first,
    );
    // A gallery: the series' folder holds the pages and is its one chapter.
    final isSeriesFolder = virtualPath == seriesPath && isDirectory;
    // Any other folder that is not a chapter folder the scanner found inside
    // the series' own folder is one the user picked for an import, and may
    // be ~/Pictures: its pages go, and nothing else in it or around it.
    final isPickedFolder =
        isDirectory &&
        !isSeriesFolder &&
        !(inLocalFolder &&
            seriesPath.isNotEmpty &&
            p.posix.isWithin(seriesPath, virtualPath));
    if (mangaDirectory.isEmpty) {
      // Outside the local folders the folder a chapter lies in is the
      // user's, not one the app made: it stays, even with nothing in it. (A
      // phone's kept copy is in a folder of the app's, which the sweep after
      // the removal deletes.)
      mangaDirectory = isSeriesFolder
          ? resolvedPath
          : inLocalFolder && !isPickedFolder
          ? p.dirname(resolvedPath)
          : '';
      // `local/Name.cbz`: a file lying directly in a local folder.
      aboveIsLocalFolder =
          !isSeriesFolder &&
          virtualPath.split('/').length == 2 &&
          inLocalFolder;
    }
    try {
      if (isSeriesFolder) {
        deleteLocalGalleryPages(resolvedPath);
      } else if (isPickedFolder) {
        deleteLocalPickedFolderPages(
          resolvedPath,
          keepFolder: isLocalFolderRoot(resolvedPath, localFolders),
        );
      } else {
        deleteLocalChapterFiles(resolvedPath);
      }
    } catch (_) {}
  }
  // The caller removes this folder once it is empty. A local folder is the
  // reader's own, picked in the settings: it stays, even with nothing in it.
  if (aboveIsLocalFolder || isLocalFolderRoot(mangaDirectory, localFolders)) {
    return '';
  }
  return mangaDirectory;
}

/// Whether [directory] is one of the configured local folders itself.
@visibleForTesting
bool isLocalFolderRoot(String directory, List<LocalFolder> folders) {
  if (directory.isEmpty) return false;
  return folders.any((folder) {
    final path = folder.path?.trim();
    return path != null && path.isNotEmpty && p.equals(directory, path);
  });
}

/// Deletes the pages of a gallery, a series whose folder holds its images
/// itself: those images, and nothing else.
///
/// The folder is the series as much as the chapter, so it may hold what is
/// not a page: notes, a metadata file, a sub-folder. Deleting it whole, as a
/// chapter folder is, would take those too.
@visibleForTesting
void deleteLocalGalleryPages(String resolvedPath) {
  for (final entity in Directory(resolvedPath).listSync(followLinks: false)) {
    if (entity is File && isLocalImageFile(entity.path)) entity.deleteSync();
  }
}

/// Deletes the pages of a folder of images picked for an import: those
/// images, then the folder only if nothing else is left in it and it is not
/// to be kept ([keepFolder]: a configured local folder, picked itself).
///
/// The app did not make that folder. Deleted whole, as a chapter folder of a
/// scanned series is, it took its sub-folders and other files with it.
@visibleForTesting
void deleteLocalPickedFolderPages(
  String resolvedPath, {
  bool keepFolder = false,
}) {
  deleteLocalGalleryPages(resolvedPath);
  final folder = Directory(resolvedPath);
  if (!keepFolder && folder.listSync().isEmpty) folder.deleteSync();
}

/// Deletes what a local chapter's path points at: its archive, video or epub
/// file or, for a chapter the folder scanner made out of a folder of images,
/// that folder.
///
/// Only files used to be deleted. A folder was skipped (`File.existsSync()`
/// is false for one), so the series kept all its files while its rows were
/// wiped, and the next scan added it back as new, without its history.
@visibleForTesting
void deleteLocalChapterFiles(String resolvedPath) {
  switch (FileSystemEntity.typeSync(resolvedPath)) {
    case FileSystemEntityType.directory:
      Directory(resolvedPath).deleteSync(recursive: true);
    case FileSystemEntityType.notFound:
      break;
    default:
      File(resolvedPath).deleteSync();
  }
}

/// Deletes the downloaded chapter files for a regular (non-local-archive)
/// manga from disk, cleans up the corresponding Isar download records, and
/// removes the manga's download directory if no chapters remain (including any
/// leftover metadata/cover-only folder from earlier chapter deletions).
Future<void> _deleteDownload(Manga manga) async {
  final downloadedIds = (await downloadRepository.getAllIds()).toSet();

  if (downloadedIds.isNotEmpty) {
    final chaptersById = <int, Chapter>{};
    if (manga.chapters.isAttached) {
      for (final chapter in manga.chapters) {
        if (chapter.id != null) chaptersById[chapter.id!] = chapter;
      }
    }
    if (manga.id != null) {
      for (final chapter in chapterRepository.getAllByMangaId(manga.id)) {
        if (chapter.id != null) chaptersById[chapter.id!] = chapter;
      }
    }
    for (final chapter in chaptersById.values) {
      if (!downloadedIds.contains(chapter.id)) continue;
      chapter.manga.value ??= manga;
      await chapter.deleteDownloadedFiles();
    }
  }
  // Also catches leftover metadata/cover-only folders when no chapter
  // download records remain in Isar.
  await cleanupEmptyDownloadDirectoryForManga(manga);
}

/// Shows a dialog for importing local files (zip, cbz, epub, video).
void showImportLocalDialog(BuildContext context, ItemType itemType) {
  final l10n = l10nLocalizations(context)!;
  final filesText = switch (itemType) {
    ItemType.anime => ".mp4, .mkv, .avi, and more",
    // The picker's own list, so that every format named here can be picked:
    // .rar and .cbr used to be promised and then greyed out.
    _ => importFileExtensions(itemType).map((e) => '.$e').join(', '),
  };
  // A folder of images goes through the files picker where it takes one
  // (macOS), and through a button of its own where a desktop has two pickers.
  final folderButton = importHasFolderButton(itemType, defaultTargetPlatform);
  final takesFolders =
      folderButton || importPickerTakesFolders(itemType, defaultTargetPlatform);
  bool isLoading = false;
  bool splitChapters = true;
  showDialog(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => Consumer(
        builder: (context, ref, child) {
          Future<void> import({bool folder = false}) async {
            setState(() => isLoading = true);
            LocalImportResult? result;
            try {
              final paths = await pickLocalImportPaths(
                itemType,
                folder: folder,
              );
              // Several files are as often unrelated one-shots as the
              // chapters of one series, and merging the first kind had to be
              // undone by hand: ask, with the likelier answer marked.
              // Dismissing the sheet imports nothing.
              final onePerFile = paths.length < 2
                  ? false
                  : context.mounted
                  ? await _askOnePerFile(context, l10n, paths)
                  : null;
              if (paths.isNotEmpty && onePerFile != null) {
                // read, not watch: a callback has nothing to rebuild.
                result = await ref.read(
                  importArchivesFromFileProvider(
                    itemType: itemType,
                    null,
                    init: true,
                    splitChapters: splitChapters,
                    paths: paths,
                    onePerFile: onePerFile,
                  ).future,
                );
              }
            } catch (e, s) {
              // What the picker and the database throw. Uncaught, it skipped
              // the lines below and left the dialog on its spinner for good,
              // Cancel off and the PopScope refusing back and the barrier.
              // Say what failed and give the dialog back, so another file
              // can be tried.
              toastError(e, stack: s, source: 'import_local_file');
              if (context.mounted) setState(() => isLoading = false);
              return;
            }
            // Nothing got in and nothing was there already: an archive with
            // no images, a damaged zip, an epub that cannot be read. The
            // dialog stays, for another file.
            if (result != null && result.nothingButFailures) {
              final failure = result.failed.first;
              toastError(
                failure.error,
                stack: failure.stack,
                source: 'import_local_file',
              );
              if (context.mounted) setState(() => isLoading = false);
              return;
            }
            if (result != null) toastLocalImport(l10n, result, itemType);
            if (!context.mounted) return;
            setState(() => isLoading = false);
            Navigator.pop(context);
          }

          return PopScope(
            // An import in progress finishes before the dialog goes.
            canPop: !isLoading,
            child: ShioriDialog(
              title: l10n.import_local_file,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(filesText),
                  if (takesFolders) Text(l10n.import_folder_of_images),
                  if (itemType == ItemType.novel)
                    ShioriSwitchRow(
                      title: l10n.split_epub_chapters,
                      subtitle: l10n.split_epub_chapters_description,
                      value: splitChapters,
                      onChanged: isLoading
                          ? null
                          : (v) => setState(() => splitChapters = v),
                    ),
                ],
              ),
              actions: [
                ShioriButton.quiet(
                  label: l10n.cancel,
                  onPressed: isLoading ? null : () => Navigator.pop(context),
                ),
                if (isLoading)
                  const Padding(
                    padding: EdgeInsets.all(ShioriSpace.s8),
                    child: ShioriLoading.inline(),
                  )
                else ...[
                  if (folderButton)
                    ShioriButton.secondary(
                      icon: Symbols.folder_open_rounded,
                      label: l10n.import_folder,
                      onPressed: () => import(folder: true),
                    ),
                  ShioriButton(
                    icon: Symbols.archive_rounded,
                    label: l10n.import_files,
                    onPressed: import,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    ),
  );
}

/// Asks whether [paths] are a series each (true) or the chapters of one
/// (false); null when the sheet is dismissed.
Future<bool?> _askOnePerFile(
  BuildContext context,
  AppLocalizations l10n,
  List<String> paths,
) {
  final titles = paths.map(importedFileTitle).toList();
  return showShioriChoice<bool>(
    context,
    title: l10n.import_files_count(paths.length),
    selected: !looksLikeOneSeries(titles),
    options: [
      ShioriChoice(
        true,
        l10n.import_as_separate_series(paths.length),
        subtitle: l10n.import_as_separate_series_subtitle,
      ),
      ShioriChoice(
        false,
        l10n.import_as_one_series,
        subtitle: l10n.import_as_one_series_subtitle(
          paths.length,
          titles.first,
        ),
      ),
    ],
  );
}

/// Says what an import did: the series and chapters it made, the files left
/// out because the library already holds them, and those it could not read.
///
/// New series come with Undo, which takes back the rows and leaves the
/// imported files where they are: a wrong answer to "one series or several"
/// is one tap to take back, not a selection to remove by hand.
void toastLocalImport(
  AppLocalizations l10n,
  LocalImportResult result,
  ItemType itemType,
) {
  for (final failure in result.failed) {
    recordError(
      failure.error,
      stack: failure.stack,
      source: 'import_local_file',
      detail: failure.path,
    );
  }
  final series = result.mangaIds.length;
  final lines = [
    [
      if (series > 0) l10n.import_done_series(series),
      // Not where it would only repeat the count before it.
      if (result.chapterCount > 0 && result.chapterCount != series)
        itemType == ItemType.anime
            ? l10n.import_done_episodes(result.chapterCount)
            : l10n.import_done_chapters(result.chapterCount),
    ].join(' · '),
    if (result.skipped.isNotEmpty)
      l10n.import_skipped_existing(result.skipped.length),
    if (result.failed.isNotEmpty)
      l10n.import_failed_files(result.failed.length),
  ].where((line) => line.isNotEmpty);
  if (lines.isEmpty) return;
  botToast(
    lines.join('\n'),
    tone: result.failed.isNotEmpty
        ? ShioriToastTone.warning
        : result.chapterCount > 0
        ? ShioriToastTone.success
        : ShioriToastTone.info,
    actions: [
      if (series > 0)
        ShioriToastAction(l10n.undo, () => _undoImport(result.mangaIds)),
    ],
  );
}

Future<void> _undoImport(List<int> mangaIds) async {
  try {
    await mangaRepository.wipeMangas(
      mangaRepository.getAllByIds(mangaIds).nonNulls.toList(),
    );
    await sweepImportedCopies();
  } catch (e, s) {
    toastError(e, stack: s, source: 'import_local_file');
  }
}

/// The detail page's "Add chapters" for a local series: picks files, adds
/// them to [manga] and says what happened. A file the series already holds
/// is skipped, which without a word would look like a button that does
/// nothing.
Future<void> addLocalChapters(
  BuildContext context,
  Manga manga, {
  required bool splitChapters,
}) async {
  final l10n = l10nLocalizations(context)!;
  // Taken before the first await: the page may be gone when the picker
  // closes, and the import is to run all the same.
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    final paths = await pickLocalImportPaths(manga.itemType);
    if (paths.isEmpty) return;
    final result = await container.read(
      importArchivesFromFileProvider(
        itemType: manga.itemType,
        manga,
        init: false,
        splitChapters: splitChapters,
        paths: paths,
      ).future,
    );
    if (result.nothingButFailures) {
      final failure = result.failed.first;
      toastError(
        failure.error,
        stack: failure.stack,
        source: 'import_local_file',
      );
      return;
    }
    toastLocalImport(l10n, result, manga.itemType);
  } catch (e, s) {
    toastError(e, stack: s, source: 'import_local_file');
  }
}
