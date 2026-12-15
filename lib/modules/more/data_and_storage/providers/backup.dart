import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/backup_compression.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/category_repository.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/custom_button_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/history_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/repositories/source_preference_repository.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:mangayomi/repositories/update_repository.dart';
import 'package:mangayomi/services/backup_password_storage.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/localized_message.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/share.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shiori/shiori.dart';
part 'backup.g.dart';

@riverpod
Future<void> doBackUp(
  Ref ref, {
  required List<int> list,
  required String path,
  required BuildContext? context,
}) async {
  final compression = ref.read(backupCompressionLevelProvider);
  final compressionLevel = compression.clamp(0, 9).toInt();
  try {
    final zipPath = await writeMangayomiBackupZip(
      list: list,
      directory: path,
      compressionLevel: compressionLevel,
    );
    if (context != null && context.mounted) {
      // The share button outlives the dialog this context belongs to, so
      // everything it needs is read before the dialog closes.
      final l10n = context.l10n;
      final box = context.findRenderObject() as RenderBox?;
      final origin = box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size;
      Navigator.pop(context);
      botToast(
        "Backup created!",
        tone: ShioriToastTone.success,
        second: 5,
        actions: [
          // The button used to be hidden on Linux, where share_plus throws on
          // a file. shareOrCopy answers there with the backup's path on the
          // clipboard, which is the thing a Linux user wanted from it anyway.
          ShioriToastAction(l10n.share, () {
            shareOrCopy(
              ShareParams(
                files: [XFile(zipPath)],
                subject: p.basename(zipPath),
                title: l10n.share_backup_file,
                sharePositionOrigin: origin,
              ),
            );
          }),
        ],
      );
    }
  } catch (e, s) {
    if (context != null) {
      recordError(e, stack: s, source: 'backup');
      if (context.mounted) {
        botToast(
          "Backup failed: $e",
          tone: ShioriToastTone.error,
          second: 7,
          maxLines: 3,
        );
      }
    } else {
      // An automatic backup: nobody is waiting on it, and one that failed
      // in silence failed the same way at every later run while the user
      // believed their library was being backed up.
      toastError(
        e,
        stack: s,
        source: 'auto_backup',
        message: localizedMessage(
          (l10n) => l10n.auto_backup_failed(errorToastMessage(e)),
        ),
      );
    }
  }
}

Future<String> writeMangayomiBackupZip({
  required List<int> list,
  required String directory,
  int compressionLevel = 6,
  bool encrypt = true,
  bool includeCookies = true,
}) async {
  Map<String, dynamic> datas = {};
  datas.addAll({"version": "2"});
  if (list.contains(0)) {
    final res = mangaRepository.getFavorites().map((e) => e.toJson()).toList();
    datas.addAll({"manga": res});
  }
  if (list.contains(1)) {
    final res = categoryRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"categories": res});
  }
  if (list.contains(2)) {
    final res = chapterRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"chapters": res});
    final res_ = downloadRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"downloads": res_});
  }
  if (list.contains(3)) {
    final res = trackRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"tracks": res});
  }
  if (list.contains(4)) {
    final res = historyRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"history": res});
  }
  if (list.contains(5)) {
    final res = updateRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"updates": res});
  }
  if (list.contains(6)) {
    final res = settingsRepository
        .getAll()
        .map(
          // The sources' login sessions, left out on request: a restore
          // without them keeps the device's own.
          (e) =>
              includeCookies ? e.toJson() : (e.toJson()..remove('cookiesList')),
        )
        .toList();
    datas.addAll({"settings": res});
  } else {
    final setting = Settings()..themeIsDark = isTv;
    datas.addAll({
      "settings": [setting.toJson()],
    });
  }
  if (list.contains(7)) {
    final res = sourcePreferenceRepository
        .getAll()
        .map((e) => e.toJson())
        .toList();
    datas.addAll({"extensions_preferences": res});
  }
  if (list.contains(8)) {
    final res_ = trackRepository
        .getAllPreferences()
        .map((e) => e.toJson())
        .toList();
    datas.addAll({"trackPreferences": res_});
  }
  if (list.contains(9)) {
    final res = sourceRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"extensions": res});
  }
  if (list.contains(10)) {
    final res = customButtonRepository.getAll().map((e) => e.toJson()).toList();
    datas.addAll({"customButtons": res});
  }
  String? encryptionPassword;
  if (encrypt &&
      (settingsRepository.currentOrNull?.backupEncryptionEnabled ?? false)) {
    encryptionPassword = await BackupPasswordStorage.get();
    if (encryptionPassword == null) {
      throw Exception(
        'Backup encryption is enabled but no password is set. '
        'Re-enter it in Data and Storage settings.',
      );
    }
    datas.addAll({"backupEncryptionPassword": encryptionPassword});
  }
  final regExp = RegExp(r'[^a-zA-Z0-9 .()\-\s]');
  final name =
      'mangayomi_${DateTime.now().toString().replaceAll(regExp, '_').replaceAll(' ', '_')}';
  final backupFilePath = p.join(directory, "$name.backup.db");
  final zipPath = p.join(directory, "$name.backup");
  await writeBackupZipInBackground(
    datas,
    backupFilePath,
    zipPath,
    compressionLevel,
    encryptionPassword,
  );
  return zipPath;
}

/// Encodes, writes and zips the backup on a worker isolate.
///
/// A cover set by hand or read from a local file is a byte list, which JSON
/// spells out number by number: a library of imported series made hundreds of
/// megabytes of text, and encoding and compressing it here froze the app for
/// seconds at every automatic backup and before every merge. A function of its
/// own, so the closure sent to the isolate holds these values and nothing else
/// of the caller's.
@visibleForTesting
Future<void> writeBackupZipInBackground(
  Map<String, dynamic> datas,
  String backupFilePath,
  String zipPath,
  int compressionLevel,
  String? encryptionPassword,
) => Isolate.run(() async {
  final file = File(backupFilePath);
  var zipCreated = false;
  var zipped = false;
  try {
    await file.writeAsString(jsonEncode(datas));
    final zipEncoder = ZipFileEncoder(password: encryptionPassword);
    zipEncoder.create(zipPath, level: compressionLevel);
    zipCreated = true;
    await zipEncoder.addFile(file);
    await zipEncoder.close();
    zipped = true;
  } finally {
    // Awaited, and whether or not zipping worked (a full disk, a folder that
    // went away): the isolate ends with this function, and the unzipped copy,
    // password included, must not be left behind.
    if (file.existsSync()) await file.delete();
    // A zip cut short opens as a corrupt backup.
    if (zipCreated && !zipped && File(zipPath).existsSync()) {
      await File(zipPath).delete();
    }
  }
});
