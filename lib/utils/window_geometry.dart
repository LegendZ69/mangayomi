// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
// window_manager's own dependency, the one it places windows with; the
// version is pinned through it.
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

/// Saves and restores desktop window size and position across sessions.
class WindowGeometry {
  static const _fileName = 'window_geometry.json';

  /// How much of the window's top strip has to be on a display for the saved
  /// position to be used: enough title bar to grab and drag the window.
  static const _titleBarHeight = 40.0;
  static const _minVisibleWidth = 100.0;
  static const _minVisibleHeight = 20.0;

  /// The bounds the window last had while neither maximized nor full screen.
  /// They are saved in place of the maximized frame, so that unmaximizing
  /// after a restart gives the window its own size back.
  static Rect? _normalBounds;

  static bool _saving = false;
  static bool _saveAgain = false;

  @visibleForTesting
  static void debugReset() => _normalBounds = null;

  static Future<File> get _file async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/$_fileName');
  }

  /// Restore saved window geometry, if available.
  static Future<void> restore() async {
    try {
      final file = await _file;
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString());
      final width = (json['width'] as num?)?.toDouble();
      final height = (json['height'] as num?)?.toDouble();
      final x = (json['x'] as num?)?.toDouble();
      final y = (json['y'] as num?)?.toDouble();
      final isMaximized = json['isMaximized'] as bool? ?? false;

      final hasSize =
          width != null && height != null && width > 100 && height > 100;
      if (hasSize) {
        await windowManager.setSize(Size(width, height));
      }
      if (x != null && y != null) {
        final size = hasSize
            ? Size(width, height)
            : await windowManager.getSize();
        final saved = Offset(x, y) & size;
        // The display the window was on may be gone (an unplugged monitor),
        // and no platform moves a window back onto a screen by itself: it
        // would open out of sight. It then stays where the system puts it.
        final position = restorablePosition(saved, await _displayAreas());
        if (position != null) {
          await windowManager.setPosition(position);
          if (hasSize) _normalBounds = saved;
        }
      }
      if (isMaximized) {
        await windowManager.maximize();
      }
    } catch (_) {
      // Ignore errors from corrupted or missing file
    }
  }

  /// The visible area of every connected display, empty when they cannot be
  /// read.
  static Future<List<Rect>> _displayAreas() async {
    try {
      final displays = await screenRetriever.getAllDisplays();
      return [
        for (final display in displays)
          if (display.visiblePosition case final origin?)
            origin & (display.visibleSize ?? display.size),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Where to put a window saved with the bounds [saved], given the visible
  /// areas of the connected [displays]: its own position when enough of its
  /// title bar lands on one of them, otherwise null. With no displays known
  /// there is nothing to judge by, and the saved position is kept.
  @visibleForTesting
  static Offset? restorablePosition(Rect saved, List<Rect> displays) {
    if (displays.isEmpty) return saved.topLeft;
    final titleBar = Rect.fromLTWH(
      saved.left,
      saved.top,
      saved.width,
      _titleBarHeight,
    );
    for (final display in displays) {
      final visible = titleBar.intersect(display);
      if (visible.width >= _minVisibleWidth &&
          visible.height >= _minVisibleHeight) {
        return saved.topLeft;
      }
    }
    return null;
  }

  /// Save current window geometry to disk.
  static Future<void> save() async {
    // Resize and move events come in bursts. Saves run one at a time, or two
    // writes of different lengths could interleave and leave a file that no
    // longer parses; one asked for meanwhile runs once more afterwards.
    if (_saving) {
      _saveAgain = true;
      return;
    }
    _saving = true;
    try {
      do {
        _saveAgain = false;
        await _saveOnce();
      } while (_saveAgain);
    } finally {
      _saving = false;
    }
  }

  static Future<void> _saveOnce() async {
    try {
      // A full-screen frame is no window size to come back to, and Windows
      // reports a minimized window at -32000, -32000: the last saved
      // geometry stays.
      if (await windowManager.isFullScreen() ||
          await windowManager.isMinimized()) {
        return;
      }
      final isMaximized = await windowManager.isMaximized();
      var bounds = await windowManager.getBounds();
      if (isMaximized) {
        bounds = _normalBounds ?? bounds;
      } else {
        _normalBounds = bounds;
      }
      final json = jsonEncode({
        'width': bounds.width,
        'height': bounds.height,
        'x': bounds.left,
        'y': bounds.top,
        'isMaximized': isMaximized,
      });
      final file = await _file;
      await file.writeAsString(json);
    } catch (_) {
      // Ignore write errors
    }
  }
}
