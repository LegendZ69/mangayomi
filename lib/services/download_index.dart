import 'dart:io';

import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';
import 'package:mangayomi/services/downloaded_chapter.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:mangayomi/utils/reg_exp_matcher.dart';
import 'package:path/path.dart' as p;

/// What a download of a chapter left in one series directory, as the
/// downloader writes it and the readers look for it.
enum DiskCopy {
  none,

  /// `<name>.cbz`, under the raw or the sanitised name.
  archive,

  /// An episode's `<name>.mp4`.
  video,

  /// A novel chapter's `.html` beside the chapter folders, where older
  /// builds wrote it.
  looseHtml,

  /// A novel chapter's `.html` inside its folder.
  folderHtml,

  /// A folder of pages, starting at `001`.
  pages,
}

/// Looks in [seriesDirectory] for what a download of the chapter called
/// [name], whose folder is [folderName], left there: the same files
/// `deleteDownloadedFiles` removes.
///
/// Each name is asked of the filesystem rather than compared with a listing,
/// so a name it matches its own way (case, Unicode normalisation on a Mac
/// drive) is found as the readers find it.
Future<DiskCopy> findDiskCopy(
  Directory seriesDirectory, {
  required String name,
  required String folderName,
}) async {
  final sanitised = name.replaceForbiddenCharacters(' ');
  Future<bool> fileThere(String fileName) async {
    final path = p.join(seriesDirectory.path, fileName);
    // The raw name is part of some of these paths, and a name with "../" in
    // it must not find a file of another series.
    return p.isWithin(seriesDirectory.path, path) && await File(path).exists();
  }

  if (await fileThere('$name.cbz') || await fileThere('$sanitised.cbz')) {
    return DiskCopy.archive;
  }
  if (await fileThere('$sanitised.mp4')) return DiskCopy.video;
  final folder = Directory(p.join(seriesDirectory.path, folderName));
  if (await folder.exists()) {
    // The novel reader takes the one .html in the folder, whatever sanitiser
    // named it.
    try {
      await for (final entity in folder.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.html')) {
          return DiskCopy.folderHtml;
        }
      }
    } on FileSystemException {
      // There but unreadable: kept as present, never restored from.
      return DiskCopy.pages;
    }
    for (final extension in knownPageImageExtensions) {
      if (await File(p.join(folder.path, '${padIndex(0)}$extension'))
          .exists()) {
        return DiskCopy.pages;
      }
    }
  }
  if (await fileThere('$name.html') || await fileThere('$sanitised.html')) {
    return DiskCopy.looseHtml;
  }
  return DiskCopy.none;
}

/// Whether [copy] is enough to mark a chapter of [itemType] as downloaded
/// when it has no record: an archive, written once and complete by
/// construction, an episode's video or a novel chapter's page, which the
/// player and the novel reader already open from disk with no record at all.
/// Never a folder of pages: only the record tells a complete one from an
/// interrupted one.
bool canRestoreMark(DiskCopy copy, ItemType itemType) => switch (itemType) {
  ItemType.manga => copy == DiskCopy.archive,
  ItemType.anime => copy == DiskCopy.video,
  ItemType.novel => copy == DiskCopy.folderHtml,
};

/// What a check of the downloaded marks found.
class DownloadIndexDiff {
  const DownloadIndexDiff({
    required this.checked,
    this.staleIds = const [],
    this.restorable = const [],
  }) : unreachable = false;

  /// The download folder could not be read, so nothing was looked at: a
  /// missing volume must never read as "everything was deleted".
  const DownloadIndexDiff.unreachable()
    : unreachable = true,
      checked = 0,
      staleIds = const [],
      restorable = const [];

  final bool unreachable;

  /// How many chapters marked as downloaded were looked for.
  final int checked;

  /// The records of chapters marked as downloaded whose files are gone.
  final List<int> staleIds;

  /// Library chapters with no record whose files are on disk.
  final List<Chapter> restorable;

  bool get isClean => staleIds.isEmpty && restorable.isEmpty;
}

/// Whether the download folder can be read: storage access granted, and the
/// folder there, or, for the default location before the first download made
/// it, the folder it goes in. A missing custom location is never read as
/// empty: an unplugged drive or SD card leaves its parent (`/storage`, a
/// Linux mount point) in place, and every mark would read as stale.
Future<bool> downloadRootReachable() async {
  final storage = StorageProvider();
  if (!await storage.requestPermission()) return false;
  final root = await storage.getDirectory();
  if (root == null) return false;
  if (await root.exists()) return true;
  final defaultRoot = await storage.getDefaultDirectory();
  if (defaultRoot == null || !p.equals(root.path, defaultRoot.path)) {
    return false;
  }
  return Directory(p.dirname(root.path)).exists();
}

/// Compares every chapter marked as downloaded with the disk, and every
/// library chapter with no record with what lies in its series' folder.
/// Changes nothing; [applyDownloadIndexDiff] applies what it found.
///
/// A download in flight or queued is left alone, as is a series whose folder
/// is there but cannot be read, and local archives, which are not downloads.
Future<DownloadIndexDiff> checkDownloadIndex({
  Future<List<Directory>> Function(Chapter chapter) directoriesOf =
      _directoriesOf,
  Future<bool> Function() rootReachable = downloadRootReachable,
}) async {
  if (!await rootReachable()) return const DownloadIndexDiff.unreachable();

  final rows = downloadRepository.getAll();
  final recorded = {for (final row in rows) row.id};
  final markedBySeries = <int, List<Chapter>>{};
  final staleIds = <int>[];
  var checked = 0;
  for (final row in rows) {
    final id = row.id;
    if (id == null || row.isDownload != true) continue;
    if (row.isStartDownload == true || isDownloadScheduled(id)) continue;
    final chapter = row.chapter.value;
    final manga = chapter?.manga.value;
    if (manga?.isLocalArchive ?? false) continue;
    checked++;
    if (chapter == null || manga?.id == null || chapter.name == null) {
      // The chapter or its series is gone: the mark points at nothing.
      staleIds.add(id);
      continue;
    }
    (markedBySeries[manga!.id!] ??= []).add(chapter);
  }

  for (final chapters in markedBySeries.values) {
    final directories = await _readableDirectories(
      await directoriesOf(chapters.first),
    );
    if (directories == null) continue;
    for (final chapter in chapters) {
      if (!await _onDisk(directories, chapter)) staleIds.add(chapter.id!);
    }
  }

  final restorable = <Chapter>[];
  for (final manga in mangaRepository.getFavoritesNonLocalArchive()) {
    final chapters = [
      for (final chapter in chapterRepository.getAllByMangaId(manga.id))
        if (chapter.name != null &&
            !recorded.contains(chapter.id) &&
            !isDownloadScheduled(chapter.id))
          chapter,
    ];
    if (chapters.isEmpty) continue;
    // Only the downloads folder, never the local folders older builds
    // downloaded to: those also hold the user's own comics, which may carry
    // a chapter's name, and a mark makes "Delete download" delete the file.
    // The novel reader looks only there too.
    final directories = await _readableDirectories(
      (await directoriesOf(chapters.first)).take(1).toList(),
    );
    if (directories == null || directories.isEmpty) continue;
    for (final chapter in chapters) {
      final folderName = await _folderNameOf(chapter);
      for (final directory in directories) {
        final copy = await findDiskCopy(
          directory,
          name: chapter.name!,
          folderName: folderName,
        );
        if (canRestoreMark(copy, manga.itemType)) {
          restorable.add(chapter);
          break;
        }
      }
    }
  }

  return DownloadIndexDiff(
    checked: checked,
    staleIds: staleIds,
    restorable: restorable,
  );
}

/// Applies what [checkDownloadIndex] found: the stale records go and the
/// chapters found on disk are marked. No file is touched. The library, the
/// chapter list and the filters follow through the downloads they watch.
Future<void> applyDownloadIndexDiff(DownloadIndexDiff diff) async {
  if (diff.unreachable) return;
  if (diff.staleIds.isNotEmpty) {
    await downloadRepository.unmarkDownloaded(diff.staleIds);
  }
  if (diff.restorable.isNotEmpty) {
    await downloadRepository.markDownloaded(diff.restorable);
  }
}

Future<List<Directory>> _directoriesOf(Chapter chapter) =>
    downloadedMangaDirectories(chapter);

/// Those of [directories] that are there, or null when one is there but
/// cannot be read: a series whose files cannot be seen is left alone rather
/// than read as empty.
Future<List<Directory>?> _readableDirectories(
  List<Directory> directories,
) async {
  final readable = <Directory>[];
  for (final directory in directories) {
    if (!await directory.exists()) continue;
    try {
      await directory.list().take(1).toList();
    } on FileSystemException {
      return null;
    }
    readable.add(directory);
  }
  return readable;
}

Future<bool> _onDisk(List<Directory> directories, Chapter chapter) async {
  final folderName = await _folderNameOf(chapter);
  for (final directory in directories) {
    final copy = await findDiskCopy(
      directory,
      name: chapter.name!,
      folderName: folderName,
    );
    if (copy != DiskCopy.none) return true;
  }
  return false;
}

/// The name the downloader gives [chapter]'s folder, the same under every
/// series directory.
Future<String> _folderNameOf(Chapter chapter) async => p.basename(
  (await StorageProvider().getMangaChapterDirectory(
    chapter,
    mangaMainDirectory: Directory('series'),
  ))!.path,
);
