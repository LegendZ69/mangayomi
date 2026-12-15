/// The choices Settings › Player offers for how long the controls stay up.
const playerControlsHideDelayChoices = [2, 3, 4, 5, 8, 15];

/// How long the player's controls stay up after the last touch or key.
///
/// [seconds] is the setting; null keeps what the player always did: 3 s on
/// a phone or a desktop, 4 s on the TV's own controls, which a remote reaches
/// one press at a time.
Duration controlsHideDelay({required int? seconds, required bool tv}) {
  if (seconds != null && seconds > 0) return Duration(seconds: seconds);
  return Duration(seconds: tv ? 4 : 3);
}

/// Some touch screens report one physical tap as two quick ones: the first
/// shows the controls and the second, arriving a moment later, hid them
/// again. A tap this soon after the one that showed them is taken as that
/// echo, not as a wish to hide them.
const echoTapWindow = Duration(milliseconds: 350);

/// Whether a tap at [now] is the echo of the one that showed the controls
/// at [revealedAt] (null when no tap showed them).
bool isEchoTap({required DateTime? revealedAt, required DateTime now}) {
  if (revealedAt == null) return false;
  final since = now.difference(revealedAt);
  return !since.isNegative && since < echoTapWindow;
}
