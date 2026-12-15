import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// Tells a click on the desktop video from a double click.
///
/// A click toggles playback once [window] has passed without a second one;
/// the second click of a double click toggles fullscreen instead and drops
/// the first one's toggle. Both are decided here, on the release: the tap
/// recognizer reports the release before the tap, so a playback toggle armed
/// on the tap came after the double click had cancelled it, and a double
/// click paused the video too.
class VideoClickHandler {
  VideoClickHandler({
    required this.onClick,
    required this.onDoubleClick,
    this.window = kDoubleTapTimeout,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final VoidCallback onClick;
  final VoidCallback onDoubleClick;
  final Duration window;
  final DateTime Function() _now;

  DateTime? _lastClick;
  Timer? _pendingClick;

  /// A click on the video was released.
  void clickUp() {
    _pendingClick?.cancel();
    _pendingClick = null;
    final now = _now();
    final last = _lastClick;
    if (last != null && now.difference(last) < window) {
      // A third click is a new click, not the second half of another double.
      _lastClick = null;
      onDoubleClick();
      return;
    }
    _lastClick = now;
    _pendingClick = Timer(window, onClick);
  }

  void dispose() => _pendingClick?.cancel();
}

/// The volume step of a mouse wheel notch over the video, the same as the
/// arrow keys': up is louder. Null when the scroll has no vertical part.
double? volumeStepForScroll(Offset scrollDelta) {
  if (scrollDelta.dy < 0) return 5.0;
  if (scrollDelta.dy > 0) return -5.0;
  return null;
}

/// [current] moved by [delta], between silence and [maxVolume]: 100 plus
/// the volume boost cap, the ceiling the player is started with.
double nextPlayerVolume(
  double current,
  double delta, {
  double maxVolume = 100.0,
}) => (current + delta).clamp(0.0, maxVolume);

/// The level each player had before it was muted. Kept by player rather than
/// in a widget: the speaker button goes with the controls each time they
/// hide, and it and the M key used to keep a level each.
final Expando<double> _levelBeforeMute = Expando('levelBeforeMute');

/// The volume a mute toggle gives [player] (any object standing for one
/// player), now at [current]: silence, or back to the level it had before it
/// was muted, full volume when that is not known.
double muteToggleVolume(Object player, double current) {
  if (current > 0.0) {
    _levelBeforeMute[player] = current;
    return 0.0;
  }
  final level = _levelBeforeMute[player];
  _levelBeforeMute[player] = null;
  return level != null && level > 0.0 ? level : 100.0;
}
