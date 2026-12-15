import 'package:flutter/foundation.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

/// The slowest and the fastest speed the player offers anywhere.
const minPlaybackSpeed = 0.25;
const maxPlaybackSpeed = 3.0;

/// The speed an episode starts at: the one the last episode ended with when
/// [remember] is on and one was kept, else [fallback] (the default speed).
/// A kept value out of the player's range (an old or edited backup) is
/// brought back into it.
double startSpeed({
  required bool remember,
  required double? saved,
  required double fallback,
}) {
  if (!remember || saved == null || !saved.isFinite || saved <= 0) {
    return fallback;
  }
  return saved.clamp(minPlaybackSpeed, maxPlaybackSpeed);
}

/// Carries the playback speed from one episode to the next while
/// Settings › Player › Remember speed is on.
///
/// The option is read when the player is built, since dispose() can no
/// longer read providers. The speed is written to the settings once, when
/// the player closes, and not on every change: a held "speed up" gesture
/// never reaches the player's [speed] notifier, so it is never what gets
/// remembered.
class PlaybackSpeedMemory {
  PlaybackSpeedMemory(this._speed)
    : remember = settingsRepository.current.rememberPlayerSpeed ?? false {
    if (remember) _speed.addListener(_onSpeed);
  }

  final ValueListenable<double> _speed;
  final bool remember;

  /// The speed a player was last set to, kept here as well as in the
  /// settings (as RememberedPlayerVolume does): the next episode's player
  /// usually starts before the previous one is disposed, which is when the
  /// setting is written.
  static double? _last;

  @visibleForTesting
  static void forget() => _last = null;

  /// Set once the episode has been given its starting speed: a player
  /// closed before then still shows 1×, which must not replace the kept one.
  bool _started = false;

  void _onSpeed() {
    if (_started) _last = _speed.value;
  }

  double start(double fallback) {
    _started = true;
    return startSpeed(
      remember: remember,
      saved: _last ?? settingsRepository.current.playerSpeed,
      fallback: fallback,
    );
  }

  void save(double speed) {
    if (!remember || !_started) return;
    // The latest speed of any player: the next episode's may already have
    // been changed while this one was still closing.
    final latest = _last ?? speed;
    // This device's own state, like the volume: not a settings change that
    // should win the next sync.
    settingsRepository.updateLocalState((s) => s.playerSpeed = latest);
  }
}
