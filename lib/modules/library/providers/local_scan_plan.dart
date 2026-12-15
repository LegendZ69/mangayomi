// What a local folder holds, read from the filesystem alone: which of its
// entries are titles, of what kind and with which chapters, and which were
// left out and why. Split out of file_scanner.dart: this never touches Isar,
// Riverpod or toasts, so the layout rules can be tested on a temporary
// directory. The scanner applies the plan to the database.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/local_file_classifier.dart';
import 'package:mangayomi/services/archive_reader/providers/archive_reader_providers.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:path/path.dart' as p;

/// How a title lies on disk.
enum LocalTitleShape {
  /// `Series/Chapter/pages`, `Series/file.cbz`, `Series/Episode.mp4`,
  /// `Series/Book.epub`: a folder whose entries are the chapters.
  chapters,

  /// `Gallery/001.jpg`: a folder that holds its pages itself. The folder is
  /// both the series and its one chapter.
  looseGallery,

  /// `Name.cbz`, `Film.mkv`, `Book.epub` lying directly in the local folder.
  /// The file is both the series and its one chapter.
  singleFile,
}

/// Why an entry of a local folder did not become a title.
enum LocalScanSkipReason {
  /// Nothing in it, hidden files aside.
  emptyFolder,

  /// Files, but none the app can open; [LocalScanSkip.detail] names up to
  /// three of their extensions.
  noSupportedContent,

  /// One image, or artwork only (a poster, a banner): not pages to read.
  tooFewImages,

  /// The pages, archives or videos sit one folder lower than a chapter may.
  nestedTooDeep,

  /// A file that should open and does not; [LocalScanSkip.detail] is the
  /// error.
  unreadable,
}

@immutable
class LocalScanSkip {
  const LocalScanSkip({required this.path, required this.reason, this.detail});

  /// The folder or file left out.
  final String path;
  final LocalScanSkipReason reason;
  final String? detail;

  String get name => p.basename(path);
}

/// One chapter, episode or book of a planned title.
@immutable
class LocalChapterEntry {
  const LocalChapterEntry({
    required this.path,
    required this.isDirectory,
    required this.virtualPath,
  });

  final String path;

  /// A folder of images rather than a file.
  final bool isDirectory;

  /// What is stored as the chapter's `archivePath`.
  final String virtualPath;
}

/// One title found in a local folder.
class LocalTitlePlan {
  const LocalTitlePlan({
    required this.title,
    required this.path,
    required this.virtualPath,
    required this.itemType,
    required this.shape,
    this.files = const [],
    this.subDirs = const [],
    this.mangaChapters = const [],
    this.episodes = const [],
    this.books = const [],
  });

  final String title;

  /// The folder, or for [LocalTitleShape.singleFile] the file.
  final String path;

  /// What is stored as the series' `link`.
  final String virtualPath;

  /// What the title is when it is new. One already in the database keeps its
  /// own type, which is why the chapters are kept per type below.
  final ItemType itemType;
  final LocalTitleShape shape;

  /// The files and folders directly inside a title folder: where the scanner
  /// looks for a cover and a metadata JSON. Empty for a single file.
  final List<File> files;
  final List<Directory> subDirs;

  final List<LocalChapterEntry> mangaChapters;
  final List<LocalChapterEntry> episodes;
  final List<LocalChapterEntry> books;

  /// Only what an entry of [type] can open becomes one of its chapters: a
  /// fonts archive is not an episode, and an archive added to a novel is not
  /// an epub to parse.
  List<LocalChapterEntry> chaptersFor(ItemType type) => switch (type) {
    ItemType.manga => mangaChapters,
    ItemType.anime => episodes,
    ItemType.novel => books,
  };
}

class LocalFolderPlan {
  const LocalFolderPlan({
    required this.titles,
    required this.skipped,
    required this.entryNames,
  });

  final List<LocalTitlePlan> titles;
  final List<LocalScanSkip> skipped;

  /// The name of everything listed directly in the folder, hidden or not.
  /// Empty when the folder is empty and when it could not be listed, which
  /// cannot be told apart from here.
  final Set<String> entryNames;
}

/// What a title folder is, from what it holds.
///
/// Videos decide it unless manga chapters outnumber them: an anime folder
/// often carries a fonts or subtitles archive, or a folder of scans, and one
/// of those must not turn the whole series into a manga.
@visibleForTesting
ItemType? classifyLocalTitle({
  required int imageDirs,
  required int archives,
  required int videos,
  required int epubs,
}) {
  final mangaChapters = imageDirs + archives;
  if (videos > 0 && videos >= mangaChapters) return ItemType.anime;
  if (mangaChapters > 0) return ItemType.manga;
  if (epubs > 0) return ItemType.novel;
  return null;
}

/// The sub-directories of a title that are image chapters.
///
/// One already imported as a chapter ([isKnownChapter]) is taken as such
/// without being listed again: a scan runs often, and listing every chapter
/// folder of the whole library each time is what made it slow.
@visibleForTesting
Future<List<Directory>> localImageChapterDirs(
  List<Directory> subDirs, {
  required bool Function(Directory dir) isKnownChapter,
  Future<bool> Function(Directory dir)? holdsImages,
}) async {
  holdsImages ??= (dir) async => await firstLocalImageFile(dir) != null;
  final imageChapterDirs = <Directory>[];
  for (final subDir in subDirs) {
    if (_isIgnoredLocalSubDirectory(subDir)) continue;
    if (isKnownChapter(subDir) || await holdsImages(subDir)) {
      imageChapterDirs.add(subDir);
    }
  }
  return imageChapterDirs;
}

/// The first page of a folder of images, in the order the reader shows them
/// (`2.jpg` before `10.jpg`), or null when it holds none.
Future<File?> firstLocalImageFile(Directory dir) async {
  try {
    final entities = await listLocalDirectory(
      dir,
      logContext: 'firstLocalImageFile',
    );
    return firstPageImage(
      await localFiles(entities, logContext: 'firstLocalImageFile'),
    );
  } catch (e) {
    debugPrint(
      '[LocalLibraryScanner] firstLocalImageFile failed: '
      'path=${dir.path}, error=$e',
    );
    return null;
  }
}

/// The first image of [files] in the reader's page order.
File? firstPageImage(Iterable<File> files) {
  final images = files.where((file) => isLocalImageFile(file.path)).toList()
    ..sort((a, b) => compareArchiveReaderPaths(a.path, b.path));
  return images.firstOrNull;
}

bool _isIgnoredLocalSubDirectory(Directory dir) {
  final name = p.basename(dir.path);
  return name.startsWith('.') || name.endsWith('_subtitles');
}

// Names media managers give the pictures that describe a title. A folder
// holding nothing else is a series whose files are elsewhere, not a gallery.
const _artworkNames = {
  'cover',
  'folder',
  'poster',
  'thumbnail',
  'fanart',
  'banner',
  'logo',
  'backdrop',
};

bool _isArtwork(File file) =>
    _artworkNames.contains(p.basenameWithoutExtension(file.path).toLowerCase());

bool _isMediaFile(String path) =>
    isArchiveFile(path) || isVideoFile(path) || isEpubFile(path);

/// Reads [dir], the root of [folder], and says what the scanner should make
/// of each entry.
///
/// A folder whose entries are chapters is planned as it always was. Two
/// shapes that used to be left out are added: a folder that holds its pages
/// itself, and an archive, a video or an epub lying directly in [dir].
/// [isKnownChapter] is asked with a chapter folder's virtual path, as in
/// [localImageChapterDirs].
Future<LocalFolderPlan> planLocalFolder(
  LocalFolder folder,
  Directory dir, {
  bool Function(String virtualPath)? isKnownChapter,
}) async {
  final entities = await listLocalDirectory(
    dir,
    logContext: 'planLocalFolder root',
  );
  final titleFolders = await localDirectories(
    entities,
    logContext: 'planLocalFolder root',
  );
  final rootFiles = await localFiles(
    entities,
    logContext: 'planLocalFolder root',
  );
  final titles = <LocalTitlePlan>[];
  final skipped = <LocalScanSkip>[];

  LocalChapterEntry entry(FileSystemEntity entity, {required bool directory}) =>
      LocalChapterEntry(
        path: entity.path,
        isDirectory: directory,
        virtualPath: getLocalVirtualPath(folder, entity.path).trim(),
      );

  for (final titleFolder in titleFolders) {
    final title = p.basename(titleFolder.path);
    final virtualPath = getLocalVirtualPath(folder, titleFolder.path);
    final children = await listLocalDirectory(
      titleFolder,
      logContext: 'planLocalFolder title',
    );
    final subDirs = await localDirectories(
      children,
      logContext: 'planLocalFolder title=$title',
    );
    final files = await localFiles(
      children,
      logContext: 'planLocalFolder title=$title',
    );

    // Only directories with image files are manga chapters; subtitle/temp
    // folders must not make anime entries look like manga.
    final imageChapterDirs = await localImageChapterDirs(
      subDirs,
      isKnownChapter: (dir) =>
          isKnownChapter?.call(getLocalVirtualPath(folder, dir.path).trim()) ??
          false,
    );
    final archives = files.where((f) => isArchiveFile(f.path)).toList();
    final videos = files.where((f) => isVideoFile(f.path)).toList();
    final epubs = files.where((f) => isEpubFile(f.path)).toList();
    final itemType = classifyLocalTitle(
      imageDirs: imageChapterDirs.length,
      archives: archives.length,
      videos: videos.length,
      epubs: epubs.length,
    );
    if (itemType != null) {
      titles.add(
        LocalTitlePlan(
          title: title,
          path: titleFolder.path,
          virtualPath: virtualPath,
          itemType: itemType,
          shape: LocalTitleShape.chapters,
          files: files,
          subDirs: subDirs,
          // Each image folder and each .cbz/.zip file is a chapter; both may
          // be mixed in one manga.
          mangaChapters: [
            for (final dir in imageChapterDirs) entry(dir, directory: true),
            for (final file in archives) entry(file, directory: false),
          ],
          episodes: [for (final f in videos) entry(f, directory: false)],
          books: [for (final f in epubs) entry(f, directory: false)],
        ),
      );
      continue;
    }

    // Nothing the chapter layout knows. From here on only what used to be
    // left out is looked at, so a folder that scanned before scans the same.
    // A hidden folder (.thumbnails, .Trash) is nobody's gallery, and
    // `Film_subtitles` is where the player keeps the subtitles it downloads
    // for a lone `Film.mkv`: not a folder to report on every scan.
    if (_isIgnoredLocalSubDirectory(titleFolder)) continue;
    final images = files.where((f) => isLocalImageFile(f.path)).toList();
    final visibleSubDirs = subDirs
        .where((dir) => !_isIgnoredLocalSubDirectory(dir))
        .toList();
    // Seasons or volumes under a folder that only carries their artwork: a
    // series laid out one level too deep, never a gallery of its posters.
    if (await _anyHolds(visibleSubDirs, _isMediaFile)) {
      skipped.add(
        LocalScanSkip(
          path: titleFolder.path,
          reason: LocalScanSkipReason.nestedTooDeep,
        ),
      );
      continue;
    }
    if (images.length >= 2 && !images.every(_isArtwork)) {
      titles.add(
        LocalTitlePlan(
          title: title,
          path: titleFolder.path,
          virtualPath: virtualPath,
          itemType: ItemType.manga,
          shape: LocalTitleShape.looseGallery,
          files: files,
          subDirs: subDirs,
          mangaChapters: [entry(titleFolder, directory: true)],
        ),
      );
      continue;
    }
    skipped.add(
      LocalScanSkip(
        path: titleFolder.path,
        reason: await _skipReason(children, images, visibleSubDirs),
        detail: images.isEmpty ? _unsupportedExtensions(files) : null,
      ),
    );
  }

  // Files lying directly in the local folder, which only folders used to be
  // read from. Sorted, so that which of Name.cbz and Name.zip keeps the bare
  // name does not depend on the order the folder is listed in.
  final names = {for (final title in titles) title.title};
  final singles = rootFiles.where((f) => _isMediaFile(f.path)).toList()
    ..sort((a, b) => compareArchiveReaderPaths(a.path, b.path));
  for (final file in singles) {
    final single = entry(file, directory: false);
    // Browse opens a local entry by its name: beside a folder (or a file) of
    // the same name, the file keeps its extension to stay reachable.
    var title = p.basenameWithoutExtension(file.path);
    if (!names.add(title)) {
      title = p.basename(file.path);
      names.add(title);
    }
    final isArchive = isArchiveFile(file.path);
    final isVideo = !isArchive && isVideoFile(file.path);
    titles.add(
      LocalTitlePlan(
        title: title,
        path: file.path,
        virtualPath: single.virtualPath,
        itemType: isArchive
            ? ItemType.manga
            : isVideo
            ? ItemType.anime
            : ItemType.novel,
        shape: LocalTitleShape.singleFile,
        mangaChapters: [if (isArchive) single],
        episodes: [if (isVideo) single],
        books: [if (!isArchive && !isVideo) single],
      ),
    );
  }

  return LocalFolderPlan(
    titles: titles,
    skipped: skipped,
    entryNames: {for (final entity in entities) p.basename(entity.path)},
  );
}

/// Whether one of [dirs] directly holds a file [test] accepts.
Future<bool> _anyHolds(
  List<Directory> dirs,
  bool Function(String path) test,
) async {
  for (final dir in dirs) {
    final files = await localFiles(
      await listLocalDirectory(dir, logContext: 'planLocalFolder below'),
      logContext: 'planLocalFolder below',
    );
    if (files.any((file) => test(file.path))) return true;
  }
  return false;
}

Future<LocalScanSkipReason> _skipReason(
  List<FileSystemEntity> children,
  List<File> images,
  List<Directory> visibleSubDirs,
) async {
  if (children.every((child) => isHiddenSystemFile(child.path))) {
    return LocalScanSkipReason.emptyFolder;
  }
  // Series/Volume 1/Chapter 1/pages: the pages are there, a folder lower
  // than a chapter's pages may be.
  for (final dir in visibleSubDirs) {
    final below = await localDirectories(
      await listLocalDirectory(dir, logContext: 'planLocalFolder below'),
      logContext: 'planLocalFolder below',
    );
    final lower = below
        .where((dir) => !_isIgnoredLocalSubDirectory(dir))
        .toList();
    if (await _anyHolds(
      lower,
      (path) => isLocalImageFile(path) || _isMediaFile(path),
    )) {
      return LocalScanSkipReason.nestedTooDeep;
    }
  }
  return images.isEmpty
      ? LocalScanSkipReason.noSupportedContent
      : LocalScanSkipReason.tooFewImages;
}

/// Up to three extensions of [files], to say what was found instead of
/// something to read: ".pdf, .txt".
String? _unsupportedExtensions(List<File> files) {
  final extensions = {
    for (final file in files)
      if (!isHiddenSystemFile(file.path) && p.extension(file.path).isNotEmpty)
        p.extension(file.path).toLowerCase(),
  }.toList()..sort();
  return extensions.isEmpty ? null : extensions.take(3).join(', ');
}
