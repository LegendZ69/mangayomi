import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class LocalDirectoryAccess {
  static const _channel = MethodChannel(
    'com.kodjodevf.mangayomi.local_directory_access',
  );

  static Future<String?> pickDirectory() async {
    if (!Platform.isIOS) return null;
    return _channel.invokeMethod<String>('pickDirectory');
  }

  /// Lets the user pick a folder: through the app's own picker on iOS, which
  /// keeps access to it across launches, and file_picker's elsewhere.
  static Future<String?> pickFolder() => chooseFolder(
    isIOS: Platform.isIOS,
    iosPicker: pickDirectory,
    otherPicker: () => FilePicker.getDirectoryPath(
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    ),
  );

  /// Picks by platform, not by a null answer. The iOS picker also answers null
  /// when it is cancelled, and falling back on that opened a second picker
  /// whose folder never went through the app's own access registration.
  @visibleForTesting
  static Future<String?> chooseFolder({
    required bool isIOS,
    required Future<String?> Function() iosPicker,
    required Future<String?> Function() otherPicker,
  }) => isIOS ? iosPicker() : otherPicker();

  static Future<List<LocalDirectoryEntry>?> listDirectory(String path) async {
    if (!Platform.isIOS) return null;
    final result = await _channel.invokeMethod<List<dynamic>>('listDirectory', {
      'path': path,
    });
    if (result == null) return null;
    return result
        .whereType<Map>()
        .map(
          (entry) => LocalDirectoryEntry(
            path: entry['path'] as String? ?? '',
            type: entry['type'] as String? ?? 'other',
          ),
        )
        .where((entry) => entry.path.isNotEmpty)
        .toList();
  }
}

class LocalDirectoryEntry {
  final String path;
  final String type;

  const LocalDirectoryEntry({required this.path, required this.type});

  bool get isDirectory => type == 'directory';
  bool get isFile => type == 'file';
}
