import 'dart:convert';
import 'dart:io'; // For I/O-operations
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/services/local_directory_resolver.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/modules/library/providers/local_file_classifier.dart';
import 'package:mangayomi/modules/library/providers/local_scan_plan.dart';
import 'package:mangayomi/modules/library/providers/local_scan_report.dart';
import 'package:mangayomi/services/archive_reader/providers/archive_reader_providers.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:mangayomi/utils/localized_message.dart';
import 'package:path/path.dart' as p; // For manipulating file system paths
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart'; // Has Manga model and ItemType enum
import 'package:mangayomi/models/chapter.dart'; // Has Chapter model with archivePath
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:shiori/shiori.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart'; // Annotations for code generation
export 'package:mangayomi/modules/library/providers/local_scan_plan.dart'
    show classifyLocalTitle, localImageChapterDirs;
export 'package:mangayomi/services/local_folders.dart';
part 'file_scanner.g.dart';

@riverpod
class LocalFoldersState extends _$LocalFoldersState {
  @override
  List<LocalFolder> build() {
    final settings = settingsRepository.current;
    return normalizeLocalFolders(
      settings.namedLocalFolders ??
          settings.localFolders
              ?.map((e) => LocalFolder.fromPath(path: e))
              .toList() ??
          [],
    );
  }

  void set(List<LocalFolder> value) {
    final currentDownloadFolderName =
        settingsRepository.current.downloadLocalFolderName;
    state = normalizeLocalFolders(value);
    final downloadFolderName = resolveDownloadFolderName(
      currentDownloadFolderName,
      [LocalFolder(name: 'local'), ...state],
    );
    settingsRepository.update((s) {
      s
        ..localFolders = state.map((e) => e.path ?? '').toList()
        ..namedLocalFolders = state
        ..downloadLocalFolderName = downloadFolderName;
    });
  }
}

@riverpod
class DownloadLocalFolderNameState extends _$DownloadLocalFolderNameState {
  @override
  String? build() {
    return settingsRepository.current.downloadLocalFolderName;
  }

  void set(String? value) {
    state = value;
    setDownloadLocalFolderName(value);
  }
}

/// Scans `Mangayomi/local` folder (if exists) for Mangas/Animes and imports in library.
///
/// **Folder structure:**
/// ```
/// Mangayomi/local/MangaName/CustomCover.jpg (optional)
/// Mangayomi/local/MangaName/Chapter1/Page1.jpg
/// Mangayomi/local/MangaName/Chapter2.cbz
/// Mangayomi/local/AnimeName/Episode1.mp4
/// Mangayomi/local/NovelName/NovelName.epub
/// Mangayomi/local/GalleryName/Page1.jpg (a folder that holds its pages)
/// Mangayomi/local/OneShot.cbz (also .mp4, .epub: a file on its own)
/// ```
/// **Supported filetypes:** (taken from lib/modules/library/providers/local_archive.dart, line 98)
/// ```
/// Videotypes:   mp4, mov, avi, flv, wmv, mpeg, mkv
/// Imagetypes:   jpg, jpeg, png, webp
/// Archivetypes: cbz, zip, cbt, tar
/// Other types: epub
/// ```
@riverpod
Future<void> scanLocalLibrary(Ref ref) async {
  // Callers often await/ignore .future without listening, which would dispose
  // this auto-dispose provider mid-scan and break every ref use below.
  final keepAlive = ref.keepAlive();
  // Taken once, after the first await (a provider may not change another
  // while it is being built), and kept: it outlives this scan's own ref.
  LocalScanState? status;
  LocalScanReport? report;
  try {
    // Get /local directory
    final defaultFolder = await getDefaultLocalFolder();
    final notifier = ref.read(localScanStateProvider.notifier);
    notifier.started();
    status = notifier;
    final customFolders = ref.read(localFoldersStateProvider);
    final localFolders = [?defaultFolder, ...customFolders];
    var found = const LocalScanReport();
    for (final folder in localFolders) {
      try {
        found = found.merge(await _scanDirectory(ref, folder, localFolders));
      } catch (e, stackTrace) {
        // One folder failing must not keep the following ones from being
        // scanned, nor reach a caller that only wanted the library refreshed.
        recordError(e, stack: stackTrace, source: 'local_library_scan');
        _toastScanFailureOnce(
          'folder:${folder.path}',
          localizedMessage((l10n) => l10n.error_getting_local_library(e)),
        );
      }
    }
    report = found.finished(DateTime.now());
  } finally {
    // Also when the scan threw: the row that started it must not spin on.
    status?.finished(report);
    keepAlive.close();
  }
}

// What the scans of this session already reported or gave up on. A scan runs
// at launch, on demand and after every download: without this, one unreadable
// file or oversized cover would be read and toasted again each time.
final _scanFailuresThisSession = <String>{};

void _toastScanFailureOnce(String key, String message) {
  if (!_scanFailuresThisSession.add(key)) return;
  botToast(message, tone: ShioriToastTone.error, second: 4);
}

// The scanner's trace: every folder, every title and a preview of its file
// names. debugPrint also prints in release, where a large library queued
// hundreds of KB of it per scan and left the file names in the device log.
void _scanLog(String message) {
  if (kDebugMode) debugPrint(message);
}

/// Copies a title folder's metadata JSON onto [manga] and says whether
/// anything changed.
///
/// Only Mangayomi's own metadata.json is sure to hold every key with the
/// expected type; the folder may just as well hold the details.json or
/// series.json of another app. A value that is missing or of another type
/// leaves the field as it is, so the title never loses its name.
@visibleForTesting
bool applyLocalMetadata(Manga manga, Object? decoded) {
  if (decoded is! Map) return false;
  var changed = false;
  final name = decoded['name'];
  if (name is String && name.trim().isNotEmpty && name != manga.name) {
    manga.name = name;
    changed = true;
  }
  final description = decoded['description'];
  if (description is String && description != manga.description) {
    manga.description = description;
    changed = true;
  }
  final artist = decoded['artist'];
  if (artist is String && artist != manga.artist) {
    manga.artist = artist;
    changed = true;
  }
  final author = decoded['author'];
  if (author is String && author != manga.author) {
    manga.author = author;
    changed = true;
  }
  final genre = decoded['genre'];
  if (genre is List) {
    final genres = genre.whereType<String>().toList();
    if (!listEquals(genres, manga.genre)) {
      manga.genre = genres;
      changed = true;
    }
  }
  // The index Mangayomi writes. Other apps number their statuses differently
  // or write a string: guessing would show the wrong status.
  final status = decoded['status'];
  if (status is int &&
      status >= 0 &&
      status < Status.values.length &&
      Status.values[status] != manga.status) {
    manga.status = Status.values[status];
    changed = true;
  }
  return changed;
}

Future<LocalScanReport> _scanDirectory(
  Ref ref,
  LocalFolder localFolder,
  List<LocalFolder> localFolders,
) async {
  final folderName = localFolder.name?.trim();
  final dirPath = localFolder.path?.trim();
  _scanLog(
    '[LocalLibraryScanner] _scanDirectory start: '
    'name=${folderName?.isNotEmpty == true ? folderName : '<empty>'}, '
    'path=${dirPath?.isNotEmpty == true ? dirPath : '<empty>'}, '
    'platform=${Platform.operatingSystem}, '
    'platformVersion=${Platform.operatingSystemVersion}, '
    'configuredFolders=${localFolders.length}',
  );
  _scanLog(
    '[LocalLibraryScanner] configured local folders: '
    '${localFolders.map(_debugLocalFolder).join(' | ')}',
  );
  if (dirPath == null || dirPath.isEmpty) {
    debugPrint(
      '[LocalLibraryScanner] _scanDirectory skipped: empty path for '
      'folder=${folderName?.isNotEmpty == true ? folderName : '<empty>'}',
    );
    return const LocalScanReport();
  }

  final resolvedDirectory = await resolveLocalDirectoryPath(
    dirPath,
    logContext: '_scanDirectory',
  );
  final resolvedDirPath = resolvedDirectory.path;
  final dir = Directory(resolvedDirPath);
  if (resolvedDirPath != dirPath) {
    _scanLog(
      '[LocalLibraryScanner] _scanDirectory using resolved path: '
      'original=$dirPath, resolved=$resolvedDirPath',
    );
  }
  localFolder = LocalFolder(name: localFolder.name, path: resolvedDirPath);
  localFolders = replaceLocalFolder(localFolders, dirPath, localFolder);
  // Don't do anything if /local doesn't exist
  if (!resolvedDirectory.probe.exists) {
    debugPrint(
      '[LocalLibraryScanner] _scanDirectory skipped: directory does not exist '
      'or is not accessible: $dirPath',
    );
    // Said only when something is lost by it: the app's own folder is simply
    // absent for whoever never put a file in it.
    final series = (await mangaRepository.getAllLocal())
        .where(
          (m) => _isUnderLocalFolder(
            localVirtualPathFromStoredPath(m.link, localFolders),
            folderName,
          ),
        )
        .length;
    if (series == 0 && folderName == 'local') return const LocalScanReport();
    return LocalScanReport(
      unavailableFolders: [
        LocalScanUnavailableFolder(
          name: folderName ?? '',
          path: dirPath,
          reason: LocalFolderUnavailableReason.notFound,
          seriesCount: series,
        ),
      ],
    );
  }

  final dateNow = DateTime.now().millisecondsSinceEpoch;
  // Off unless asked for: a new series waits in Browse, under Local source.
  final addToLibrary =
      settingsRepository.current.autoAddLocalSeriesToLibrary ?? false;

  // Fetch all existing mangas in library that are in /local (or \local)
  final List<Manga> existingMangas = await mangaRepository.getAllLocal();
  final mangaMap = <String, Manga>{};
  for (final m in existingMangas) {
    final link = m.link;
    if (link == null || link.trim().isEmpty) continue;
    final virtualPath = localVirtualPathFromStoredPath(link, localFolders);
    final existing = mangaMap[virtualPath];
    if (existing == null ||
        (m.id != null && existing.id != null && m.id! < existing.id!)) {
      mangaMap[virtualPath] = m;
    }
  }

  // Fetch all chapters for existing mangas
  final existingMangaIds = existingMangas.map((m) => m.id);
  // Not asked with no id: the query then has no condition left and goes
  // through every chapter of the database.
  final existingChapters = existingMangas.isEmpty
      ? <Chapter>[]
      : await chapterRepository.getAllByMangaIds(existingMangaIds);

  // Map where the key is manga ID and the value is a set of chapter paths.
  final chaptersMap = <int, Set<String>>{};

  // Add manga.Ids with all the corresponding relative! paths (Manga/Chapter)
  for (var chap in existingChapters) {
    if (chap.archivePath == null || chap.archivePath!.isEmpty) continue;
    String path = localVirtualPathFromStoredPath(
      chap.archivePath!,
      localFolders,
    );
    // For the given manga ID, add the path to its associated set.
    // If there's no entry for the manga ID yet, create a new empty set.
    chaptersMap.putIfAbsent(chap.mangaId!, () => <String>{}).add(path);
  }

  // Collect all chapter paths chaptersMap into a single set for easy lookup.
  final existingPaths = chaptersMap.values.expand((s) => s).toSet();
  List<Manga> processedMangas = <Manga>[];
  // A chapter to save, with the series it belongs to: a gallery or a lone
  // file is its own series, so the series is not always the folder above.
  final newChapters =
      <({String path, bool isFolder, String virtualPath, String seriesPath})>[];

  // If newMangas > 0, save all collected Mangas in library first to get a Manga ID
  int newMangas = 0;
  // The links of the series this scan creates, to find their ids once saved.
  final newMangaPaths = <String>{};
  var seriesSeen = 0;

  /// helper function to add chapters to newChapters list
  void addNewChapters(String seriesPath, List<LocalChapterEntry> items) {
    for (final chapter in items) {
      final relPath = chapter.virtualPath;
      // Skip if the relative path is empty (invalid entry).
      if (relPath.isEmpty) continue;

      if (!existingPaths.contains(relPath)) {
        newChapters.add((
          path: chapter.path,
          isFolder: chapter.isDirectory,
          virtualPath: relPath,
          seriesPath: seriesPath,
        ));
        existingPaths.add(relPath);
      }
    }
  }

  // What the folder holds, read before anything is written.
  final plan = await planLocalFolder(
    localFolder,
    dir,
    isKnownChapter: existingPaths.contains,
  );
  final skipped = [...plan.skipped];
  _scanLog(
    '[LocalLibraryScanner] _scanDirectory root entries: '
    'path=$resolvedDirPath, total=${plan.entryNames.length}, '
    'titles=${plan.titles.length}, skipped=${skipped.length}',
  );

  // Iterate over each title found (a Manga, an Anime or a Novel)
  for (final title in plan.titles) {
    final files = title.files;
    final itemType = title.itemType;
    String relativePath = title.virtualPath;
    _scanLog(
      '[LocalLibraryScanner] _scanDirectory title scan: '
      'title=${title.title}, relativePath=$relativePath, '
      'shape=${title.shape.name}, type=${itemType.name}, '
      'folders=${title.subDirs.length}, files=${files.length}',
    );
    // Does Manga/Anime already exist in library?
    bool existingManga = mangaMap.containsKey(relativePath);

    // An archive lying on its own is opened before it becomes a series: any
    // .zip can sit in a folder, and one without pages would be a series that
    // never opens. Its cover comes out of the same read.
    Uint8List? loneArchiveCover;
    if (!existingManga &&
        title.shape == LocalTitleShape.singleFile &&
        itemType == ItemType.manga) {
      final (cover, problem) = await _readLoneArchive(ref, title.path);
      if (problem != null) {
        skipped.add(
          LocalScanSkip(
            path: title.path,
            reason: LocalScanSkipReason.unreadable,
            detail: problem,
          ),
        );
        continue;
      }
      loneArchiveCover = cover;
    }

    // Create new Manga entry if it doesn't already exist
    Manga manga;
    if (existingManga) {
      manga = mangaMap[relativePath]!;
      if (manga.link != relativePath) {
        manga.link = relativePath;
        manga.lastUpdate = dateNow;
      }
      // An earlier scan could save a title without its name or genres (a
      // metadata JSON lacking those keys), which the library and the detail
      // page cannot show: the folder gives the name back.
      if (manga.name == null || manga.genre == null) {
        manga.name ??= title.title;
        manga.genre ??= [];
        manga.lastUpdate = dateNow;
      }
    } else {
      manga = Manga(
        favorite: addToLibrary,
        source: 'local',
        author: '',
        artist: '',
        genre: [],
        imageUrl: '',
        lang: '',
        link: relativePath,
        name: title.title,
        status: Status.unknown,
        description: '',
        isLocalArchive: true,
        itemType: itemType,
        dateAdded: dateNow,
        lastUpdate: dateNow,
        sourceId: null,
      );
      newMangas++;
      newMangaPaths.add(relativePath);
    }

    // Detect a cover in the item root, otherwise derive one from the first
    // local chapter so local-only folders do not fall back to the blank image.
    final imageFiles = files.where((f) => isLocalImageFile(f.path)).toList();
    final coverFile = _findCoverFile(imageFiles);
    Uint8List? coverBytes;
    // What the cover is read from, remembered when it turns out too large.
    String? coverSource;
    if (loneArchiveCover != null) {
      coverSource = 'cover:${title.path}';
      coverBytes = loneArchiveCover;
    } else if (coverFile != null) {
      try {
        final coverLength = await coverFile.length();
        final source = 'cover:${coverFile.path}:$coverLength';
        // Read and decoded only when it can be new. A cover of the stored
        // size is the one already imported: comparing sizes first spares
        // every scan a read and a decode per title. One found too large is
        // never stored, so its size alone would bring it back each time.
        if (coverLength != manga.customCoverImage?.length &&
            !_scanFailuresThisSession.contains(source)) {
          coverSource = source;
          coverBytes = await coverFile.readAsBytes();
          if (itemType == ItemType.manga &&
              await _isMostlyBlankWhiteImage(coverBytes)) {
            coverBytes = await _readPagesCover(ref, title);
          }
        }
      } catch (e) {
        _toastScanFailureOnce(
          coverFile.path,
          localizedMessage((l10n) => l10n.error_reading_cover_image(e)),
        );
      }
    } else if (itemType == ItemType.manga && manga.customCoverImage == null) {
      final source = 'cover:${title.path}';
      if (!_scanFailuresThisSession.contains(source)) {
        coverSource = source;
        coverBytes = await _readPagesCover(ref, title);
      }
    }

    // No cover found leaves the one the title has: it may come from its epub
    // or have been chosen in the app, and removing it here was written back
    // as soon as anything else in the folder changed.
    if (coverBytes != null) {
      final coverImage = coverBytes.getCoverImage;
      if (coverImage == null) {
        // Too large to store, which getCoverImage has just said: neither
        // read nor reported again before the next launch.
        if (coverSource != null) _scanFailuresThisSession.add(coverSource);
      } else if (!_sameBytes(manga.customCoverImage, coverImage)) {
        manga.customCoverImage = coverImage;
        manga.lastUpdate = dateNow;
      }
    }

    final metadataFile = _findMetadataFile(files);
    if (metadataFile != null) {
      try {
        final str = await metadataFile.readAsString();
        // Marked as updated only when a field changed: doing it on every
        // scan rewrote the title and moved it to the top of the "last
        // update" order each time.
        if (applyLocalMetadata(manga, jsonDecode(str))) {
          manga.lastUpdate = dateNow;
        }
      } catch (e) {
        _toastScanFailureOnce(
          metadataFile.path,
          localizedMessage((l10n) => l10n.error_reading_metadata(e)),
        );
      }
    }

    processedMangas.add(manga);
    // Not plan.titles: a lone archive that did not open is listed as
    // skipped, and must not be counted twice.
    seriesSeen++;

    // Scan chapters/episodes. Only what the entry can open becomes one: a
    // fonts archive is not an episode, and an archive added to a novel is
    // not an epub to parse.
    // For a manga each image folder and each .cbz/.zip file (both may be
    // mixed in one manga), for an anime each .mp4, for a novel each .epub.
    addNewChapters(relativePath, title.chaptersFor(manga.itemType));
  }

  // The series of this folder that are no longer in it. Looked for among
  // the names the folder was listed with, never by asking the disk again:
  // on iOS only the listing sees into a folder the reader picked.
  final missingMangaIds = <int>[];
  final removedBrowseOnly = <Manga>[];
  final unavailableFolders = <LocalScanUnavailableFolder>[];
  final plannedPaths = {for (final title in plan.titles) title.virtualPath};
  final orphans = [
    for (final manga in existingMangas)
      if (manga.link != null &&
          manga.link!.trim().isNotEmpty &&
          _isOrphanInFolder(
            localVirtualPathFromStoredPath(manga.link, localFolders),
            folderName: folderName,
            plannedPaths: plannedPaths,
            entryNames: plan.entryNames,
          ))
        manga,
  ];
  if (orphans.isNotEmpty && plan.entryNames.isEmpty) {
    // Nothing was listed at all: emptied, or not readable right now (a
    // permission withdrawn, a share half mounted). The two look the same,
    // so no series is removed or offered for removal on that evidence.
    unavailableFolders.add(
      LocalScanUnavailableFolder(
        name: folderName ?? '',
        path: dirPath,
        reason: LocalFolderUnavailableReason.emptyOrUnreadable,
        seriesCount: orphans.length,
      ),
    );
  } else {
    // Library favorites stay behind Details -> Remove so their history is
    // never dropped without confirmation; browse-only entries are pruned so
    // Local source reflects what is still on disk.
    for (final manga in orphans) {
      if (manga.favorite ?? false) {
        if (manga.id != null) missingMangaIds.add(manga.id!);
      } else if (manga.id != null) {
        removedBrowseOnly.add(manga);
      }
    }
  }

  _scanLog(
    '[LocalLibraryScanner] _scanDirectory scan summary: '
    'folder=$resolvedDirPath, processedMangas=${processedMangas.length}, '
    'newMangas=$newMangas, newChapters=${newChapters.length}',
  );

  final changedMangas = <Manga>[];
  for (var manga in processedMangas) {
    if (manga.lastUpdate == dateNow) {
      // Filter out items that haven't been changed
      changedMangas.add(manga);
    }
  }
  try {
    // Save all new and changed items to the library
    await mangaRepository.putAll(changedMangas);
  } catch (e) {
    botToast(
      "Database write error. Manga/Anime couldn't be saved: $e",
      tone: ShioriToastTone.error,
      second: 4,
    );
  }

  // If new Mangas have been added (no Id to save Chapters)
  final addedMangaIds = <int>[];
  if (newMangas > 0) {
    // Copy processedMangas
    List<Manga> newAddedMangas = processedMangas;
    // Fetch all existing mangas in library that are in /local (or \local)
    final savedMangas = await mangaRepository.getAllLocal();
    // Save all retrieved Manga objects (now with id) matching the processedMangas list
    // Matched through a set: comparing every saved title with every
    // processed one froze the interface for seconds on a large folder.
    final processedPaths = {
      for (final m in processedMangas)
        localVirtualPathFromStoredPath(m.link, localFolders),
    };
    newAddedMangas = savedMangas
        .where(
          (m) => processedPaths.contains(
            localVirtualPathFromStoredPath(m.link, localFolders),
          ),
        )
        .toList();
    processedMangas.clear();
    processedMangas = newAddedMangas;
    addedMangaIds.addAll([
      for (final m in newAddedMangas)
        if (newMangaPaths.contains(
          localVirtualPathFromStoredPath(m.link, localFolders),
        ))
          ?m.id,
    ]);
  }

  final chaptersToSave = <Chapter>[];
  // The titles the chapters below change: the only ones to write back.
  final touchedMangas = <Manga>{};
  final mangaByPath = {
    for (var m in processedMangas)
      localVirtualPathFromStoredPath(m.link, localFolders): m,
  };

  // iterate through newChapters elements: the chapter's path on disk, whether
  // it is a folder of images, its virtual path and that of its series
  for (var newChapter in newChapters) {
    final chapterPath = newChapter.path;
    final virtualChapterPath = newChapter.virtualPath;
    final manga = mangaByPath[newChapter.seriesPath];
    if (manga != null) {
      try {
        if (manga.itemType == ItemType.novel) {
          final book = await parseEpubFromPath(
            epubPath: chapterPath,
            fullData: true,
          );

          // Null for a cover too large to store, which must not remove the
          // one the title has.
          final cover = book.cover?.getCoverImage;
          if (cover != null) {
            manga.customCoverImage = cover;
            touchedMangas.add(manga);
          }
          final chaps = book.chapters;
          if (chaps.isNotEmpty) {
            for (int i = 0; i < chaps.length; i++) {
              final epubChapter = chaps[i];
              chaptersToSave.add(
                Chapter(
                  mangaId: manga.id,
                  name: epubChapter.name,
                  archivePath: virtualChapterPath,
                  url: epubChapter.path,
                  downloadSize: null,
                )..manga.value = manga,
              );
            }
          } else {
            chaptersToSave.add(
              Chapter(
                mangaId: manga.id,
                name: book.name,
                archivePath: virtualChapterPath,
                downloadSize: null,
              )..manga.value = manga,
            );
          }
        } else {
          final chap = Chapter(
            mangaId: manga.id,
            name:
                newChapter
                    .isFolder // If Chapter is an image folder or archive/video
                ? p.basename(chapterPath)
                : p.basenameWithoutExtension(chapterPath),
            dateUpload: dateNow.toString(),
            archivePath: virtualChapterPath,
            downloadSize: newChapter.isFolder
                ? null
                : await _chapterFileSize(chapterPath),
          );
          chaptersToSave.add(chap);
        }
      } catch (e) {
        // An epub that cannot be read (half copied, damaged, protected) is
        // left out. It used to end the scan here, before any chapter was
        // saved and before the next folders, and again on every scan.
        _toastScanFailureOnce(
          chapterPath,
          localizedMessage(
            (l10n) => l10n.error_saving_chapter_episode_to_library(e),
          ),
        );
        // Toasted once a session, listed by every scan that meets it.
        skipped.add(
          LocalScanSkip(
            path: chapterPath,
            reason: LocalScanSkipReason.unreadable,
            detail: _withoutExceptionPrefix(e),
          ),
        );
        continue;
      }
      if (manga.lastUpdate != dateNow) {
        manga.lastUpdate = dateNow;
        touchedMangas.add(manga);
      }
    }
  }
  try {
    if (touchedMangas.isNotEmpty) {
      // Just to update the lastUpdate value of not new Mangas. Only those:
      // writing every title of the folder back from the copy read when the
      // scan started undid whatever had changed in them since.
      await mangaRepository.putAll(touchedMangas.toList());
    }
  } catch (e) {
    botToast(
      localizedMessage(
        (l10n) => l10n.error_saving_chapter_episode_to_library(e),
      ),
      tone: ShioriToastTone.error,
      second: 4,
    );
  }
  var addedChapters = 0;
  try {
    if (chaptersToSave.isNotEmpty) {
      final mangaMap = {for (final m in processedMangas) m.id: m};
      await chapterRepository.writeTransactionAsync(() async {
        for (final chap in chaptersToSave) {
          final manga = mangaMap[chap.mangaId];
          if (manga != null) {
            chap.manga.value = manga;
          }
        }
        // insert chapters
        await chapterRepository.putAllAsync(chaptersToSave);

        // save link references
        for (final chap in chaptersToSave) {
          await chap.manga.save();
        }
      });
      addedChapters = chaptersToSave.length;
    }
  } catch (e) {
    botToast(
      "Database write error. Manga/Anime couldn't be saved: $e",
      tone: ShioriToastTone.error,
      second: 4,
    );
  }
  var removedCount = 0;
  if (removedBrowseOnly.isNotEmpty) {
    try {
      await mangaRepository.wipeMangas(removedBrowseOnly);
      removedCount = removedBrowseOnly.length;
    } catch (e, stackTrace) {
      recordError(e, stack: stackTrace, source: 'local_library_scan');
      missingMangaIds.addAll([
        for (final manga in removedBrowseOnly) ?manga.id,
      ]);
    }
  }
  return LocalScanReport(
    addedMangaIds: addedMangaIds,
    addedChapters: addedChapters,
    removedCount: removedCount,
    seriesSeen: seriesSeen,
    skipped: skipped,
    missingMangaIds: missingMangaIds,
    unavailableFolders: unavailableFolders,
  );
}

bool _isOrphanInFolder(
  String virtualPath, {
  required String? folderName,
  required Set<String> plannedPaths,
  required Set<String> entryNames,
}) =>
    _isUnderLocalFolder(virtualPath, folderName) &&
    !plannedPaths.contains(virtualPath) &&
    !entryNames.contains(virtualPath.split('/')[1]);

/// Whether [virtualPath] names an entry of the local folder called
/// [folderName]: `local/Title`, not `local` itself nor a path of another
/// folder.
bool _isUnderLocalFolder(String virtualPath, String? folderName) {
  if (folderName == null || folderName.isEmpty) return false;
  final parts = virtualPath.split('/');
  return parts.length >= 2 && parts.first == folderName && parts[1].isNotEmpty;
}

String _withoutExceptionPrefix(Object error) =>
    error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');

// Archives lying on their own that did not open, by path and size, with the
// reason. Not opened again by every scan of the session; a file that was
// still being copied has another size once it is whole, and is tried again.
final _unreadableLoneArchives = <String, String>{};

/// The cover of the archive at [path], or why the archive cannot be read.
Future<(Uint8List?, String?)> _readLoneArchive(Ref ref, String path) async {
  var key = path;
  try {
    key = '$path:${await File(path).length()}';
  } catch (_) {}
  final known = _unreadableLoneArchives[key];
  if (known != null) return (null, known);
  try {
    final data = await ref.read(getArchivesDataFromFileProvider(path).future);
    return (data.$3, null);
  } catch (e) {
    return (null, _unreadableLoneArchives[key] = _withoutExceptionPrefix(e));
  }
}

/// A cover for a manga that has none of its own, from its first page.
Future<Uint8List?> _readPagesCover(Ref ref, LocalTitlePlan title) async {
  switch (title.shape) {
    case LocalTitleShape.chapters:
      return _readMangaFolderCover(ref, title.subDirs, title.files);
    case LocalTitleShape.singleFile:
      return _readMangaFolderCover(ref, const [], [File(title.path)]);
    case LocalTitleShape.looseGallery:
      // The pages are the folder's own files.
      final firstPage = firstPageImage(title.files);
      if (firstPage == null) return null;
      try {
        return await firstPage.readAsBytes();
      } catch (e) {
        _toastScanFailureOnce(
          firstPage.path,
          localizedMessage((l10n) => l10n.error_reading_chapter_cover_image(e)),
        );
        return null;
      }
  }
}

File? _findCoverFile(List<File> imageFiles) {
  if (imageFiles.isEmpty) return null;
  final sorted = [...imageFiles]..sort((a, b) => a.path.compareTo(b.path));
  final namedCover = sorted.where((file) {
    final name = p.basenameWithoutExtension(file.path).toLowerCase();
    return name == 'cover' ||
        name == 'folder' ||
        name == 'poster' ||
        name == 'thumbnail' ||
        name.contains('cover');
  }).firstOrNull;
  return namedCover ?? (sorted.length == 1 ? sorted.first : null);
}

Future<Uint8List?> _readMangaFolderCover(
  Ref ref,
  List<Directory> subDirs,
  List<File> files,
) async {
  final chapterDirs =
      subDirs.where((dir) => !dir.path.endsWith("_subtitles")).toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final dir in chapterDirs) {
    final imageFile = await firstLocalImageFile(dir);
    if (imageFile == null) continue;
    try {
      return await imageFile.readAsBytes();
    } catch (e) {
      _toastScanFailureOnce(
        imageFile.path,
        localizedMessage((l10n) => l10n.error_reading_chapter_cover_image(e)),
      );
    }
  }

  final archives = files.where((file) => isArchiveFile(file.path)).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final archive in archives) {
    try {
      final data = await ref.read(
        getArchivesDataFromFileProvider(archive.path).future,
      );
      return data.$3;
    } catch (e) {
      _toastScanFailureOnce(
        archive.path,
        localizedMessage((l10n) => l10n.error_reading_archive_cover_image(e)),
      );
    }
  }
  return null;
}

/// The metadata file of a title folder: Mangayomi's own metadata.json when
/// there is one, otherwise the first by name, so that every scan reads the
/// same file whatever order the folder is listed in.
File? _findMetadataFile(List<File> files) {
  final jsonFiles = files.where((f) => isJsonFile(f.path)).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return jsonFiles
          .where((f) => p.basename(f.path).toLowerCase() == 'metadata.json')
          .firstOrNull ??
      jsonFiles.firstOrNull;
}

/// The size of a chapter file as shown in the app, or null when it cannot be
/// read. Not the synchronous calls: a first import asks for thousands of
/// them, each blocking the interface on a network or external volume.
Future<String?> _chapterFileSize(String path) async {
  try {
    return (await File(path).length()).formattedFileSize();
  } catch (_) {
    return null;
  }
}

bool _sameBytes(List<int>? a, List<int> b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<bool> _isMostlyBlankWhiteImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 12,
      targetHeight: 12,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    codec.dispose();
    if (byteData == null) return false;

    final data = byteData.buffer.asUint8List();
    var total = 0;
    var white = 0;
    for (var i = 0; i + 3 < data.length; i += 4) {
      total++;
      if (data[i] >= 250 &&
          data[i + 1] >= 250 &&
          data[i + 2] >= 250 &&
          data[i + 3] >= 250) {
        white++;
      }
    }
    return total > 0 && white / total > 0.95;
  } catch (_) {
    return false;
  }
}

String _debugLocalFolder(LocalFolder folder) {
  final name = folder.name?.trim();
  final path = folder.path?.trim();
  return 'name=${name?.isNotEmpty == true ? name : '<empty>'}, '
      'path=${path?.isNotEmpty == true ? path : '<empty>'}';
}
