import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/browse/extension/edit_code.dart';
import 'package:mangayomi/modules/more/settings/appearance/providers/app_font_family.dart';
import 'package:shiori/shiori.dart';

/// The app's font without the settings database behind it.
class _NoFont extends AppFontFamily {
  @override
  (String?, String?) build() => (null, null);
}

void main() {
  testWidgets('an input of the test keeps its own text when the function '
      'changes', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appFontFamilyProvider.overrideWith(_NoFont.new)],
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const CodeEditorPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(CodeEditorPage)),
    )!;

    await tester.tap(find.text(l10n.code_view_test));
    await tester.pumpAndSettle();
    String fieldText(String label) => tester
        .widget<EditableText>(
          find.descendant(
            of: find.widgetWithText(TextFormField, label),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;
    expect(fieldText(l10n.code_page), '1');

    await tester.tap(find.text(l10n.code_function));
    await tester.pumpAndSettle();
    await tester.tap(find.text('getDetail').last);
    await tester.pumpAndSettle();

    // The URL field takes the Page field's place; it starts empty, as the
    // URL it runs with does, not with the page number.
    expect(find.widgetWithText(TextFormField, l10n.code_page), findsNothing);
    expect(fieldText(l10n.code_url), isEmpty);
  });
}
