// What the import of picked files decides without the database or a widget:
// whether several files read as one series, whether a file is already in the
// library, and where a phone keeps the copies its picker hands over.
import 'dart:io';

import 'package:path/path.dart' as p;

// A number as a file name writes it: 12, 10.5, ０３.
final _number = RegExp(r'\p{Nd}+(?:[.,]\p{Nd}+)*', unicode: true);
final _spaces = RegExp(r'\s+');

/// Whether [names] read as the chapters of one series: the same name once the
/// numbers are taken out ("Ch 01", "Ch 02"). Unrelated one-shots differ in
/// more than a number, and are better off as a series each.
bool looksLikeOneSeries(List<String> names) {
  String shape(String name) => name
      .replaceAll(_number, '')
      .replaceAll(_spaces, ' ')
      .trim()
      .toLowerCase();
  return names.map(shape).toSet().length <= 1;
}

/// [path] in the one form two spellings of it share: absolute, with forward
/// slashes, and without the /private that macOS and iOS put before /var and
/// /tmp in some answers and not in others.
String importPathKey(String path) {
  final absolute = p.normalize(p.absolute(path)).replaceAll('\\', '/');
  final key = absolute.startsWith('/private/')
      ? absolute.substring('/private'.length)
      : absolute;
  // The same file whatever the case it is typed in.
  return Platform.isWindows ? key.toLowerCase() : key;
}

/// The file name two paths have to share to be the same import.
String importNameKey(String path) =>
    p.posix.basename(path.replaceAll('\\', '/')).toLowerCase();

/// Whether [path] lies inside one of [roots].
bool isWithinAny(String path, Iterable<String> roots) {
  final key = importPathKey(path);
  return roots.any((root) => p.posix.isWithin(importPathKey(root), key));
}

/// Whether [picked] is already in the library as one of [imported], the
/// files of that name the library's chapters point at.
///
/// The same path is the same file. So is a file of the same name and the same
/// length somewhere else: a phone's picker hands over a new copy each time.
/// With [copy] the path itself says nothing, because iOS writes every picked
/// "Vol 01.cbz" to the one temporary path, whatever is in it.
bool sameImportedFile(
  String picked,
  Iterable<String> imported, {
  bool copy = false,
}) {
  final key = importPathKey(picked);
  final elsewhere = <String>[];
  for (final path in imported) {
    if (importPathKey(path) != key) {
      elsewhere.add(path);
    } else if (!copy) {
      return true;
    }
  }
  // A folder is only ever itself: there is no length to compare.
  if (elsewhere.isEmpty || !File(picked).existsSync()) return false;
  final length = File(picked).lengthSync();
  return elsewhere.any((path) {
    try {
      return File(path).existsSync() && File(path).lengthSync() == length;
    } on FileSystemException {
      return false;
    }
  });
}

/// Moves [path], the temporary copy a phone's picker made, into a folder of
/// its own under [home] and returns where it is now.
///
/// A folder per file, named [id], so that two files of the same name never
/// meet. With [copy] the temporary one stays, for an older entry that still
/// reads it.
Future<String> keepPickedCopy(
  String path,
  Directory home,
  String id, {
  bool copy = false,
}) async {
  final folder = Directory(p.join(home.path, id));
  await folder.create(recursive: true);
  final kept = p.join(folder.path, p.basename(path));
  if (copy) {
    await File(path).copy(kept);
    return kept;
  }
  try {
    await File(path).rename(kept);
  } on FileSystemException {
    // Another volume: a rename cannot cross it.
    await File(path).copy(kept);
    try {
      await File(path).delete();
    } on FileSystemException {
      // The system clears its temporary files itself.
    }
  }
  return kept;
}

/// The folders [keepPickedCopy] made under [home] that none of
/// [storedPaths], the paths the library's chapters hold, reads any more:
/// their series was removed, or their import never reached the database.
List<Directory> unusedImportDirs(Directory home, Iterable<String> storedPaths) {
  if (!home.existsSync()) return const [];
  final folders = home.listSync(followLinks: false).whereType<Directory>();
  if (folders.isEmpty) return const [];
  // Matched on ".../<home>/<id>/...", which an absolute path and one stored
  // relative to a local folder both end in. Whatever follows the home's name
  // anywhere in a path counts as used: a folder kept by mistake costs room,
  // one deleted by mistake costs a chapter.
  final name = p.basename(home.path);
  final used = <String>{};
  for (final stored in storedPaths) {
    final parts = stored.replaceAll('\\', '/').split('/');
    for (var i = 0; i < parts.length - 1; i++) {
      if (parts[i] == name) used.add(parts[i + 1]);
    }
  }
  return [
    for (final folder in folders)
      if (!used.contains(p.basename(folder.path))) folder,
  ];
}
