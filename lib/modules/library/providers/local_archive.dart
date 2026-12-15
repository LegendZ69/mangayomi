import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/local_import_utils.dart';
import 'package:mangayomi/modules/manga/archive_reader/models/models.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/modules/manga/archive_reader/providers/archive_reader_providers.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/manga_cover_actions.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
export 'package:mangayomi/utils/manga_cover_actions.dart'
    show Uint8ListExtensions;
part 'local_archive.g.dart';

/// The extensions the import picker offers for [itemType]: every format the
/// archive reader opens. The import dialog lists the same ones, so that what
/// it names can be picked: .rar and .cbr reached the dialog's text and the
/// archive reader (#107) but not the picker, and .cbt and .tar neither.
List<String> importFileExtensions(ItemType itemType) => switch (itemType) {
  ItemType.manga => const ['cbz', 'zip', 'cbr', 'rar', 'cbt', 'tar'],
  ItemType.anime => const ['mp4', 'mov', 'avi', 'flv', 'wmv', 'mpeg', 'mkv'],
  ItemType.novel => const ['epub'],
};

/// Whether the files picker of [platform] takes folders too. Only macOS has
/// one panel for both; a folder of images is a manga chapter, nothing else.
bool importPickerTakesFolders(ItemType itemType, TargetPlatform platform) =>
    itemType == ItemType.manga && platform == TargetPlatform.macOS;

/// Whether the import dialog offers a folder picker of its own beside the
/// files one: where a desktop has two separate panels. A phone's picker hands
/// over copies of single files, never a folder.
bool importHasFolderButton(ItemType itemType, TargetPlatform platform) =>
    itemType == ItemType.manga &&
    (platform == TargetPlatform.windows || platform == TargetPlatform.linux);

/// Asks for what to import: files of [importFileExtensions] or, with
/// [folder], one folder of images. Empty when the picker was cancelled.
Future<List<String>> pickLocalImportPaths(
  ItemType itemType, {
  bool folder = false,
}) => (localImportPickerForTest ?? _systemPicker)(itemType, folder: folder);

/// Answers in the system picker's place, which a test cannot open.
@visibleForTesting
Future<List<String>> Function(ItemType itemType, {bool folder})?
localImportPickerForTest;

Future<List<String>> _systemPicker(
  ItemType itemType, {
  bool folder = false,
}) async {
  if (folder) {
    final path = await FilePicker.getDirectoryPath(
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    );
    return [?path];
  }
  if (importPickerTakesFolders(itemType, defaultTargetPlatform)) {
    return FilePicker.pickFileAndDirectoryPaths(
      type: FileType.custom,
      allowedExtensions: importFileExtensions(itemType),
    );
  }
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: importFileExtensions(itemType),
    linuxOptions: const LinuxOptions(lockParentWindow: true),
  );
  return [for (final file in files) ?file.path];
}

/// A picked path that could not be imported, with what went wrong.
typedef ImportFailure = ({String path, Object error, StackTrace stack});

/// What an import did, for the toast that says it and for its Undo.
class LocalImportResult {
  const LocalImportResult({
    this.mangaIds = const [],
    this.chapterCount = 0,
    this.skipped = const [],
    this.failed = const [],
  });

  /// The series the import created. A series it only added chapters to is
  /// not one of them.
  final List<int> mangaIds;

  /// The chapters it wrote, over all series.
  final int chapterCount;

  /// The picked paths left out because the library already holds them.
  final List<String> skipped;

  /// The picked paths that could not be read.
  final List<ImportFailure> failed;

  /// Whether all the import has to show is what it could not read.
  bool get nothingButFailures =>
      failed.isNotEmpty && chapterCount == 0 && skipped.isEmpty;
}

/// Where a phone keeps the files it imports.
///
/// Its picker does not hand over the file that was picked but a copy, in a
/// temporary folder the system empties when it likes; iOS even writes every
/// "Vol 01.cbz" to the same path. A chapter that remembered that path lost
/// its file sooner or later. A desktop's picker gives the file itself, and
/// needs none of this.
class ImportsHome {
  const ImportsHome({required this.dir, required this.pickerDirs, this.root});

  /// One folder per imported file goes in here.
  final Directory dir;

  /// Where the picker leaves its copies. Only a file from there is moved:
  /// any other path is the user's own file and stays where it is.
  final List<String> pickerDirs;

  /// The local folder [dir] is in, when a path is stored relative to it.
  final LocalFolder? root;
}

/// The phone's [ImportsHome]; null on a desktop.
Future<ImportsHome?> importsHome() =>
    (importsHomeForTest ?? _phoneImportsHome)();

/// Stands in for the phone's folders, which a test has none of.
@visibleForTesting
Future<ImportsHome?> Function()? importsHomeForTest;

Future<ImportsHome?> _phoneImportsHome() async {
  if (Platform.isAndroid) {
    // The app's own files: nothing to ask permission for, and on the same
    // volume as the cache the picker copies to, so keeping a file is a rename.
    final files = await getApplicationSupportDirectory();
    return ImportsHome(
      dir: Directory(p.join(files.path, 'imported')),
      pickerDirs: [(await getTemporaryDirectory()).path],
    );
  }
  if (Platform.isIOS) {
    // In the default local folder, so that the path is stored relative to it
    // as a scanned chapter's is: the absolute path of an iOS container
    // changes with an update. Hidden, and a level deeper than the files the
    // scanner makes chapters of, so it never shows up as a series.
    final local = await getDefaultLocalFolder();
    final path = local?.path;
    if (path == null) return null;
    return ImportsHome(
      dir: Directory(p.join(path, '.imported')),
      // tmp sits beside Documents in the container.
      pickerDirs: [
        p.join(p.dirname(p.dirname(path)), 'tmp'),
        Directory.systemTemp.path,
      ],
      root: local,
    );
  }
  return null;
}

// Imports under way. A copy is kept a moment before its chapter is written,
// and must not look unused to a sweep in between.
int _importsRunning = 0;

/// Deletes the copies kept for imports that no chapter reads any more: the
/// series was removed, the import was undone, or it failed half way. They
/// are the app's own and nothing else shows them, so nobody else would.
///
/// Does nothing on a desktop, where the library points at the user's files.
Future<void> sweepImportedCopies() async {
  try {
    final home = await importsHome();
    if (home != null) _sweep(home);
  } catch (e, s) {
    recordError(e, stack: s, source: 'import_local_file');
  }
}

// Sync from the check to the last delete: no import can start, and no chapter
// be written, between reading the paths in use and deleting the rest.
void _sweep(ImportsHome home, {int running = 0}) {
  if (_importsRunning > running) return;
  if (!home.dir.existsSync() || home.dir.listSync().isEmpty) return;
  for (final unused in unusedImportDirs(
    home.dir,
    chapterRepository.archivePaths(),
  )) {
    try {
      unused.deleteSync(recursive: true);
    } on FileSystemException {
      // Still there for the next sweep.
    }
  }
}

/// Moves the picker's temporary copy at [path] into [home] and returns the
/// path the chapter is to remember. [stillRead] leaves the temporary copy in
/// place, for an entry imported before copies were kept that reads it.
Future<String> _keepPickedCopy(
  String path,
  ImportsHome home, {
  required bool stillRead,
}) async {
  try {
    final kept = await keepPickedCopy(
      path,
      home.dir,
      '${DateTime.now().microsecondsSinceEpoch}',
      copy: stillRead,
    );
    final root = home.root;
    if (root == null) return kept;
    final relative = getLocalVirtualPath(root, kept);
    // Checked the way a reader will open it.
    return File(await resolveLocalArchivePath(relative)).existsSync()
        ? relative
        : kept;
  } catch (e, s) {
    // Not kept is how every import used to be: it reads until the system
    // clears its temporary files.
    recordError(e, stack: s, source: 'import_local_file');
    return path;
  }
}

// A folder keeps its whole name, whatever it ends in.
String _importTitle(String path) => FileSystemEntity.isDirectorySync(path)
    ? p.basename(path)
    : importedFileTitle(path);

/// Imports local files as chapters: into [mManga] when given (the detail
/// page's "Add chapters"), else into a new series named after the first of
/// them or, with [onePerFile], a series for each.
///
/// [paths] are the files, or folders of images, to import; without them the
/// picker is asked. A file the library already holds is skipped (adding to a
/// series, one that series already holds), and one that cannot be read is
/// reported: neither stops the others.
@riverpod
Future<LocalImportResult> importArchivesFromFile(
  Ref ref,
  Manga? mManga, {
  required ItemType itemType,
  required bool init,
  bool splitChapters = true,
  List<String>? paths,
  bool onePerFile = false,
}) async {
  final keepAlile = ref.keepAlive();
  _importsRunning++;
  try {
    final picked = paths ?? await pickLocalImportPaths(itemType);
    if (picked.isEmpty) return const LocalImportResult();

    final home = await importsHome();
    if (home != null) _sweep(home, running: 1);

    // What is already imported, by file name: only files of the same name
    // are worth a closer look.
    final known = <String, List<String>>{};
    void remember(String stored) =>
        known.putIfAbsent(importNameKey(stored), () => []).add(stored);
    (mManga == null
            ? chapterRepository.archivePaths()
            : chapterRepository
                  .getAllByMangaId(mManga.id)
                  .map((chapter) => chapter.archivePath ?? ''))
        .where((stored) => stored.isNotEmpty)
        .forEach(remember);

    final mangaIds = <int>[];
    final skipped = <String>[];
    final failed = <ImportFailure>[];
    var chapterCount = 0;
    final dateNow = DateTime.now().millisecondsSinceEpoch;
    final groups = mManga == null && onePerFile
        ? [
            for (final path in picked) [path],
          ]
        : [picked];
    for (final group in groups) {
      // Made with the first file that gets in, so that a group of which
      // nothing does leaves no empty series.
      Manga? created;
      for (final path in group.reversed) {
        try {
          final sameName = [
            for (final stored in known[importNameKey(path)] ?? const <String>[])
              // Stored relative to a local folder by the scanner.
              p.isAbsolute(stored)
                  ? stored
                  : await resolveLocalArchivePath(stored),
          ];
          // Set when the path is a copy the picker made, to be kept.
          final keepIn = home != null && isWithinAny(path, home.pickerDirs)
              ? home
              : null;
          if (sameImportedFile(path, sameName, copy: keepIn != null)) {
            skipped.add(path);
            continue;
          }

          // Read before anything is written or moved: a file that cannot be
          // read leaves nothing behind.
          (String, LocalExtensionType, Uint8List, String)? data =
              itemType == ItemType.manga
              ? await ref.watch(getArchivesDataFromFileProvider(path).future)
              : null;
          final book = itemType == ItemType.novel
              ? await parseEpubFromPath(epubPath: path, fullData: splitChapters)
              : null;
          final title = _importTitle(path);
          final archivePath = keepIn == null
              ? path
              : await _keepPickedCopy(
                  path,
                  keepIn,
                  stillRead: sameName.any(
                    (stored) => importPathKey(stored) == importPathKey(path),
                  ),
                );

          final manga =
              mManga ??
              (created ??= Manga(
                favorite: true,
                source: 'archive',
                author: '',
                itemType: itemType,
                genre: [],
                imageUrl: '',
                lang: '',
                link: '',
                name: title,
                dateAdded: dateNow,
                lastUpdate: dateNow,
                status: Status.unknown,
                description: '',
                isLocalArchive: true,
                artist: '',
                updatedAt: dateNow,
                sourceId: null,
              ));
          // The files come last one first, so the series ends up named after
          // the first that got in, with its cover.
          if (mManga == null) manga.name = title;
          if (init) {
            if (itemType == ItemType.manga) {
              manga.customCoverImage = data!.$3.getCoverImage;
            }
          }
          if (book?.cover != null) {
            manga.customCoverImage = book!.cover!.getCoverImage;
          }

          final List<Chapter> chapters = [];
          await mangaRepository.writeTransactionAsync(() async {
            final mangaId = await mangaRepository.putAsync(manga);
            if (book != null) {
              final chaps = book.chapters;

              if (splitChapters && chaps.isNotEmpty) {
                for (int i = 0; i < chaps.length; i++) {
                  final epubChapter = chaps[i];
                  chapters.add(
                    Chapter(
                      mangaId: mangaId,
                      name: epubChapter.name,
                      archivePath: archivePath,
                      url: epubChapter.path,
                      updatedAt: DateTime.now().millisecondsSinceEpoch,
                    )..manga.value = manga,
                  );
                }
              } else {
                // Fallback: single chapter if no spine chapters found
                chapters.add(
                  Chapter(
                    mangaId: mangaId,
                    name: book.name,
                    archivePath: archivePath,
                    updatedAt: DateTime.now().millisecondsSinceEpoch,
                  )..manga.value = manga,
                );
              }
            } else {
              chapters.add(
                Chapter(
                  name: itemType == ItemType.manga ? data!.$1 : title,
                  archivePath: archivePath,
                  mangaId: mangaId,
                  updatedAt: DateTime.now().millisecondsSinceEpoch,
                )..manga.value = manga,
              );
            }
            for (final chapter in chapters) {
              await chapterRepository.putAsync(chapter);
              await chapter.manga.save();
            }
          });
          if (mManga == null && !mangaIds.contains(manga.id)) {
            mangaIds.add(manga.id!);
          }
          chapterCount += chapters.length;
          // Picked twice in one go, it is imported once.
          remember(archivePath);
        } catch (e, s) {
          failed.add((path: path, error: e, stack: s));
        }
      }
    }
    return LocalImportResult(
      mangaIds: mangaIds,
      chapterCount: chapterCount,
      skipped: skipped,
      failed: failed,
    );
  } finally {
    _importsRunning--;
    keepAlile.close();
  }
}

const _importedFileExtensions = {
  '.mp4',
  '.mov',
  '.avi',
  '.flv',
  '.wmv',
  '.mpeg',
  '.mkv',
  '.cbz',
  '.zip',
  '.cbr',
  '.rar',
  '.cbt',
  '.tar',
  '.epub',
  '.torrent',
};

/// The title a picked file gives its entry: its name without the extension.
///
/// Only the extension at the end goes, in any case. Removing every match
/// wherever it stood made 'One.Piece.movie.01.mkv' into 'One.Pieceie.01' and
/// left 'Vol 01.CBZ' whole.
String importedFileTitle(String path) {
  final name = path.replaceAll('\\', '/').split('/').last;
  return _importedFileExtensions.contains(p.extension(name).toLowerCase())
      ? p.basenameWithoutExtension(name)
      : name;
}
