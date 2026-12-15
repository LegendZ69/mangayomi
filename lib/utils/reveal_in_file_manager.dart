import 'dart:io';

import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:path/path.dart' as p;

/// Whether a file or a folder can be shown in the system's file manager:
/// on the desktops only. A phone or a TV has no file manager to hand it to.
bool get canRevealInFileManager => isDesktop;

/// The action's name as each system calls its file manager.
String revealLabel(AppLocalizations l10n, {String? os}) =>
    switch (os ?? Platform.operatingSystem) {
      'macos' => l10n.show_in_finder,
      'windows' => l10n.show_in_file_explorer,
      _ => l10n.show_in_file_manager,
    };

/// The program that shows [path] in the file manager of [os], and its
/// arguments. Always run directly, never through a shell, so brackets,
/// spaces, quotes and any script in a series' name are only a name.
///
/// macOS and Windows select the item in its folder. Linux has no such
/// command every desktop answers, so its folder is opened instead.
({String executable, List<String> arguments}) revealCommand(
  String path, {
  required String os,
}) => switch (os) {
  'macos' => (executable: 'open', arguments: ['-R', path]),
  // "/select," and the path are two arguments: explorer reads them as one
  // command, and a path with spaces is quoted on its own. Backslashes only:
  // the local folders keep '/' paths, and explorer given one selects nothing
  // and opens Documents instead.
  'windows' => (
    executable: 'explorer.exe',
    arguments: ['/select,', p.windows.normalize(path)],
  ),
  _ => (executable: 'xdg-open', arguments: [p.dirname(path)]),
};

/// Shows [path] in the file manager. False when this device has none, or
/// the file manager could not be started; whether [path] still exists is
/// the caller's to check, so it can say so.
Future<bool> revealInFileManager(String path) async {
  if (!canRevealInFileManager) return false;
  final os = Platform.operatingSystem;
  final command = revealCommand(path, os: os);
  try {
    final result = await Process.run(
      command.executable,
      command.arguments,
      // An AppImage points LD_LIBRARY_PATH/LD_PRELOAD at its own bundled
      // libraries, which the file manager must not inherit.
      environment: os == 'linux'
          ? const {'LD_LIBRARY_PATH': '', 'LD_PRELOAD': ''}
          : null,
    );
    // explorer.exe exits with 1 even when it has opened the window.
    return os == 'windows' || result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}
