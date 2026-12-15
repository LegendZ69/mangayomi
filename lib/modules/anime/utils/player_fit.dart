import 'package:flutter/painting.dart';

/// The order the player's fit button steps through.
const playerFitCycle = [
  BoxFit.contain,
  BoxFit.cover,
  BoxFit.fill,
  BoxFit.fitHeight,
  BoxFit.fitWidth,
  BoxFit.scaleDown,
  BoxFit.none,
];

/// The fit after [current] in [playerFitCycle], back to the first after the
/// last.
BoxFit nextPlayerFit(BoxFit current) {
  final index = playerFitCycle.indexOf(current);
  return index < playerFitCycle.length - 1
      ? playerFitCycle[index + 1]
      : playerFitCycle[0];
}
