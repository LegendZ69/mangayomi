import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/anime/widgets/subtitle_section_widget.dart';
import 'package:shiori/shiori.dart';

void main() {
  late TextEditingController delay;
  late TextEditingController speed;

  setUp(() {
    delay = TextEditingController(text: '0');
    speed = TextEditingController(text: '1.00');
  });

  tearDown(() {
    delay.dispose();
    speed.dispose();
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: buildShioriTheme(
        brightness: Brightness.light,
        colors: FlexColor.schemesList[2].light,
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.phone,
      ),
      home: Scaffold(
        body: SubtitleTimingRows(
          subDelayController: delay,
          subSpeedController: speed,
        ),
      ),
    ),
  );

  Finder plus(int row) => find.byIcon(Symbols.add_rounded).at(row);

  testWidgets('a step starts from the delay typed, not the last one stepped', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(plus(0));
    await tester.pump();
    expect(delay.text, '50');

    // Typed and not submitted: the player has applied it already.
    await tester.enterText(find.byType(TextField).at(0), '-250');
    await tester.tap(plus(0));
    await tester.pump();
    expect(delay.text, '-200');
  });

  testWidgets('a step starts from the speed typed, with a comma too', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(plus(1));
    await tester.pump();
    expect(speed.text, '1.01');

    await tester.enterText(find.byType(TextField).at(1), '1.20');
    await tester.tap(plus(1));
    await tester.pump();
    expect(speed.text, '1.21');

    await tester.enterText(find.byType(TextField).at(1), '1,50');
    await tester.tap(plus(1));
    await tester.pump();
    expect(speed.text, '1.51');
  });

  testWidgets('a speed submitted with a decimal comma is kept', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField).at(1), '1,05');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(speed.text, '1.05');
  });

  testWidgets('the heading is drawn in the theme, legible on a light sheet', (
    tester,
  ) async {
    await pump(tester);
    final context = tester.element(find.byType(SubtitleTimingRows));
    expect(
      tester.widget<Text>(find.text('Subtitle delay')).style?.color,
      context.shiori.color.fgMuted,
    );
  });
}
