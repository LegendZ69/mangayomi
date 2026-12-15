import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:window_manager/window_manager.dart' show windowManager;

/// The window's pin over one viewing session, which spans several players:
/// an episode change opens the next player before the previous one is
/// disposed, or (while a stream's links load) after it. Each player kept the
/// window's state of its own: the old one's dispose un-pinned the window
/// under the new one, which later pinned it again for good on leaving.
///
/// The players and the routes around them [retain] it; the window is put
/// back the way it was found when the last one is [release]d.
class AlwaysOnTopSession {
  AlwaysOnTopSession({required this._read, required this._write});

  final Future<bool> Function() _read;
  final Future<void> Function(bool value) _write;

  int _holders = 0;

  /// Null when the window could not say: then it is left as it is.
  Future<bool?>? _original;
  bool? _pinned;

  void retain() {
    if (_holders++ == 0) {
      _original = _read().then<bool?>((value) => value, onError: (_) => null);
      _pinned = null;
    }
  }

  Future<void> release() async {
    if (_holders == 0 || --_holders > 0) return;
    final original = _original;
    final pinned = _pinned;
    _original = null;
    _pinned = null;
    if (original == null || pinned == null) return;
    final value = await original;
    if (value != null && pinned != value) await _write(value);
  }

  /// The viewer's choice in this session, else the window's own state.
  Future<bool> get pinned async => _pinned ?? await _original ?? false;

  Future<void> setPinned(bool value) {
    _pinned = value;
    return _write(value);
  }
}

/// The app's single window.
final windowAlwaysOnTopSession = AlwaysOnTopSession(
  read: () => windowManager.isAlwaysOnTop(),
  write: (value) => windowManager.setAlwaysOnTop(value),
);

// Whether the platform support AlwaysOnTop feature.
bool get platformSupportsAlwaysOnTop => !kIsWeb && isDesktop;

/// Lets a desktop screen pin its window above others, and puts the window
/// back the way it was when the screen goes away.
mixin AlwaysOnTopStateMixin<T extends StatefulWidget> on State<T> {
  bool _retained = false;

  bool _alwaysOnTop = false;

  bool get alwaysOnTop => _alwaysOnTop;

  bool get supportsAlwaysOnTop => platformSupportsAlwaysOnTop;

  @override
  void initState() {
    super.initState();
    _initAlwaysOnTop();
  }

  @override
  void dispose() {
    super.dispose();
    _disposeAlwaysOnTop();
  }

  void toggleAlwaysOnTop() {
    setState(() => _alwaysOnTop = !_alwaysOnTop);
    windowAlwaysOnTopSession.setPinned(_alwaysOnTop);
  }

  Future<void> _initAlwaysOnTop() async {
    if (supportsAlwaysOnTop) {
      _retained = true;
      windowAlwaysOnTopSession.retain();
      final pinned = await windowAlwaysOnTopSession.pinned;
      if (mounted) {
        setState(() => _alwaysOnTop = pinned);
      }
    }
  }

  Future<void> _disposeAlwaysOnTop() async {
    if (_retained) {
      _retained = false;
      await windowAlwaysOnTopSession.release();
    }
  }
}
