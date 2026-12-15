import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/utils/player_fit.dart';

void main() {
  test('the fit button steps through every fit and wraps around', () {
    var fit = BoxFit.contain;
    final seen = <BoxFit>[];
    for (var i = 0; i < playerFitCycle.length; i++) {
      fit = nextPlayerFit(fit);
      seen.add(fit);
    }
    expect(seen.last, BoxFit.contain);
    expect(seen.toSet(), playerFitCycle.toSet());
    expect(nextPlayerFit(BoxFit.none), BoxFit.contain);
  });
}
