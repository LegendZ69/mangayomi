import 'dart:convert';
import 'dart:io';

import 'package:mangayomi/modules/more/data_and_storage/providers/backup.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/backup_password_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:path/path.dart' as p;
import 'package:mangayomi/utils/error_toast.dart';
part 'pre_import_backup.g.dart';

Future<String> createLibrarySafetyBackup() async {
  final dir = await _snapshotDirectory();
  // The snapshot lies in the app's folder, shared storage on Android and
  // Documents on desktop. It is encrypted as every other backup is when the
  // user turned that on, unless no password is stored: a snapshot that
  // failed would leave the change it guards without a way back.
  final encrypt =
      (settingsRepository.currentOrNull?.backupEncryptionEnabled ?? false) &&
      await BackupPasswordStorage.get() != null;
  return writeMangayomiBackupZip(
    // Not 8, the tracker logins: they are sensitive and only in a backup the
    // user asked to have them in, and a restore of the snapshot without them
    // keeps the current ones.
    list: const [0, 1, 2, 3, 4, 5, 6, 7, 9, 10],
    directory: dir.path,
    encrypt: encrypt,
    // Nor the cookies in the settings, the sources' login sessions, for the
    // same reason (sync leaves them out too).
    includeCookies: false,
  );
}

class LibrarySafetySnapshot {
  LibrarySafetySnapshot({
    required this.backupPath,
    required this.createdAt,
    required this.description,
  });

  final String backupPath;
  final int createdAt;
  final String description;

  Map<String, dynamic> toJson() => {
    'backupPath': backupPath,
    'createdAt': createdAt,
    'description': description,
  };

  factory LibrarySafetySnapshot.fromJson(Map<String, dynamic> json) =>
      LibrarySafetySnapshot(
        backupPath: json['backupPath'] as String,
        createdAt: json['createdAt'] as int,
        description: json['description'] as String,
      );
}

const maxLibrarySnapshots = 3;

Future<void> writeLastLibrarySnapshot(LibrarySafetySnapshot snapshot) async {
  final file = await _snapshotMetaFile();
  final current = await _readSnapshots(file);
  final updated = [snapshot, ...current];
  final overflow = updated.length > maxLibrarySnapshots
      ? updated.sublist(maxLibrarySnapshots)
      : const <LibrarySafetySnapshot>[];
  for (final old in overflow) {
    final oldFile = File(old.backupPath);
    if (await oldFile.exists()) await oldFile.delete();
  }
  final kept = updated.take(maxLibrarySnapshots).toList();
  await file.writeAsString(jsonEncode(kept.map((s) => s.toJson()).toList()));
}

Future<void> clearLastLibrarySnapshot() async {
  final file = await _snapshotMetaFile();
  final current = await _readSnapshots(file);
  for (final snapshot in current) {
    final snapshotFile = File(snapshot.backupPath);
    if (await snapshotFile.exists()) await snapshotFile.delete();
  }
  if (await file.exists()) await file.delete();
}

/// Drops the snapshot at [backupPath], just rolled back to, and the newer
/// ones: they were taken after it, of states the roll back has undone.
///
/// The older ones stay. A roll back used to delete every snapshot, so the
/// changes before the one undone could no longer be undone.
Future<void> discardLibrarySnapshotsFrom(String backupPath) async {
  final file = await _snapshotMetaFile();
  final current = await _readSnapshots(file);
  // Newest first, as writeLastLibrarySnapshot keeps them.
  final index = current.indexWhere((s) => s.backupPath == backupPath);
  final dropped = index < 0
      ? const <LibrarySafetySnapshot>[]
      : current.sublist(0, index + 1);
  for (final path in {backupPath, ...dropped.map((s) => s.backupPath)}) {
    final snapshotFile = File(path);
    if (await snapshotFile.exists()) await snapshotFile.delete();
  }
  if (index < 0) return;
  final kept = current.sublist(index + 1);
  if (kept.isEmpty) {
    if (await file.exists()) await file.delete();
    return;
  }
  await file.writeAsString(jsonEncode(kept.map((s) => s.toJson()).toList()));
}

Future<List<LibrarySafetySnapshot>> _readSnapshots(File file) async {
  if (!await file.exists()) return const [];
  try {
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) return const [];
    return decoded
        .cast<Map<String, dynamic>>()
        .map(LibrarySafetySnapshot.fromJson)
        .toList();
  } catch (error, stackTrace) {
    recordError(error, stack: stackTrace, source: 'pre_import_backup');
    return const [];
  }
}

@riverpod
Future<List<LibrarySafetySnapshot>> lastLibrarySnapshot(Ref ref) async {
  final file = await _snapshotMetaFile();
  final snapshots = await _readSnapshots(file);
  final valid = <LibrarySafetySnapshot>[];
  for (final snapshot in snapshots) {
    if (await File(snapshot.backupPath).exists()) valid.add(snapshot);
  }
  return valid;
}

Future<Directory> _snapshotDirectory() async {
  final storageProvider = StorageProvider();
  final defaultDirectory = await storageProvider.getDefaultDirectory();
  final dirPath = p.join(defaultDirectory!.path, 'pre_import_backup');
  await storageProvider.createDirectorySafely(dirPath);
  return Directory(dirPath);
}

Future<File> _snapshotMetaFile() async {
  final dir = await _snapshotDirectory();
  return File(p.join(dir.path, 'last_library_snapshot.json'));
}
