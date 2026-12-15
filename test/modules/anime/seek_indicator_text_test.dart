import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/widgets/seek_indicator_text.dart';
import 'package:shiori/shiori.dart';

void main() {
  Future<void> pump(WidgetTester tester, int seconds) => tester.pumpWidget(
    MaterialApp(
      theme: buildShioriTheme(
        brightness: Brightness.dark,
        colors: FlexColor.schemesList[2].dark,
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.phone,
      ),
      home: Scaffold(
        body: Center(
          child: seekIndicatorTextWidget(
            Duration(seconds: seconds),
            Duration.zero,
          ),
        ),
      ),
    ),
  );

  testWidgets('the offset carries its sign, and none at zero', (tester) async {
    await pump(tester, 0);
    expect(find.text('00:00'), findsOneWidget);

    await pump(tester, 5);
    expect(find.text('+00:05'), findsOneWidget);

    await pump(tester, -5);
    expect(find.text('-00:05'), findsOneWidget);
  });
}
