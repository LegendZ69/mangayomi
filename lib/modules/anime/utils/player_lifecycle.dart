/// Cancels player listeners and optional platform cleanup before releasing the
/// native player. `Player.dispose()` already stops playback; racing it with a
/// separate stop call can terminate desktop builds during route disposal.
Future<void> disposePlaybackSession({
  required Iterable<Future<void>> listenerCancellations,
  Future<void> Function()? beforeDisposePlayer,
  required Future<void> Function() disposePlayer,
}) async {
  try {
    await Future.wait(listenerCancellations);
  } finally {
    try {
      await beforeDisposePlayer?.call();
    } finally {
      await disposePlayer();
    }
  }
}

/// Removes a platform texture from the render tree before native teardown.
Future<void> retirePlaybackSurface({
  required void Function() hideSurface,
  required Future<void> Function() waitForFrame,
  Duration rasterDrainDelay = const Duration(milliseconds: 100),
}) async {
  hideSurface();
  await waitForFrame();
  if (rasterDrainDelay > Duration.zero) {
    await Future<void>.delayed(rasterDrainDelay);
  }
}

bool shouldExitDesktopFullscreenOnDispose({
  required bool isDesktop,
  required bool isFullscreen,
  required bool isEpisodeReplacement,
}) => isDesktop && isFullscreen && !isEpisodeReplacement;

/// Allows hardware-accelerated video output if enabled by user settings.
/// On Windows, users can toggle this in Settings > Decoder (falls back to
/// pixel-buffer output if turned off or to resolve driver crashes).
bool shouldUseHardwareAcceleratedVideoOutput({
  required bool userEnabled,
  bool isWindows = false,
}) => userEnabled;

/// Whether a `completed` event came before the episode's real end. mpv
/// reports the end when it runs out of data too: a connection that dropped,
/// links that expired, a file cut short. The end is taken as real once
/// [position] is in the last part of the episode, the part that marks it seen
/// anyway ([seenPercent]), and never closer than a few seconds: the last
/// position can lag the event, and a container can overstate its length.
bool playbackEndedEarly({
  required Duration position,
  required Duration total,
  required int seenPercent,
}) {
  if (total <= Duration.zero) return false;
  const slack = Duration(seconds: 5);
  final unseen = total * ((100 - seenPercent.clamp(0, 100)) / 100);
  return total - position > (unseen > slack ? unseen : slack);
}

/// [target] kept inside the video. mpv counts a negative absolute time back
/// from the end, so a step back past the start would land on the last
/// seconds and end the episode. The length is a ceiling only once known.
Duration clampSeekTarget(Duration target, Duration duration) {
  if (target < Duration.zero) return Duration.zero;
  if (duration > Duration.zero && target > duration) return duration;
  return target;
}

/// Whether the position reached is due to be written down while playing, so
/// a crash, a force quit or a window closed on Linux (which exits at once)
/// loses [interval] at most rather than the whole sitting. Not before the
/// video has a length and has moved: until then the position is a zero that
/// would overwrite the place to resume from.
bool playbackProgressSaveDue({
  required Duration sinceLastSave,
  required Duration position,
  required Duration total,
  Duration interval = const Duration(seconds: 30),
}) =>
    sinceLastSave >= interval &&
    total > Duration.zero &&
    position > Duration.zero;

/// Whether a torrent's stream still has to be opened again: only when the
/// first open has loaded nothing. Opening a stream that plays would send
/// it back to where the episode was resumed from.
bool shouldReopenTorrentStream({required Duration loadedDuration}) =>
    loadedDuration <= Duration.zero;

/// Counts the players alive at once. On an episode change the next player
/// often starts before the one it replaces is disposed (always for a local or
/// downloaded file), so what a player gives back on leaving (the orientation,
/// the Discord presence) is given back by the last one only.
class LivePlayers {
  int _count = 0;

  void enter() => _count++;

  /// Whether the player leaving was the last one.
  bool leave() {
    if (_count > 0) _count--;
    return _count == 0;
  }
}

/// The volume the desktop player last had, kept here as well as in the
/// settings: the next episode's player is often created before the previous
/// one is disposed, which is when the setting is written.
class RememberedPlayerVolume {
  double? _last;

  void remember(double volume) => _last = volume;

  /// The volume to start from, [saved] being the setting's.
  double? initial(double? saved) => _last ?? saved;
}
