import 'dart:convert';
import 'dart:io';

import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:path/path.dart' as p;

/// Persists [KoharuSettings] atomically as JSON inside Mangayomi's storage directory
/// so existing Isar databases and backups remain untouched and schema-compatible.
class KoharuSettingsStore {
  KoharuSettingsStore({this.baseDirectoryResolver});

  final Future<Directory?> Function()? baseDirectoryResolver;

  static const _fileName = 'koharu_integration.json';

  Future<File?> _settingsFile() async {
    final dir = baseDirectoryResolver != null
        ? await baseDirectoryResolver!()
        : await StorageProvider().getDefaultDirectory();
    if (dir == null) return null;
    return File(p.join(dir.path, _fileName));
  }

  Future<KoharuSettings> load() async {
    try {
      final file = await _settingsFile();
      if (file == null || !await file.exists()) {
        return const KoharuSettings();
      }
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const KoharuSettings();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return KoharuSettings.fromJson(decoded);
      }
    } catch (_) {
      // Fall back to safe defaults if settings JSON is malformed.
    }
    return const KoharuSettings();
  }

  Future<void> save(KoharuSettings settings) async {
    final file = await _settingsFile();
    if (file == null) return;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(settings.toPrettyJson(), flush: true);
    await tmp.rename(file.path);
  }
}
