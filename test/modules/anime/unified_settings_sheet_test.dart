import 'package:flex_color_scheme/flex_color_scheme.dart';

import 'dart:ui' show SemanticsAction;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/widgets/unified_settings_sheet.dart';
import 'package:shiori/shiori.dart';

Widget _app(Widget Function(BuildContext context) button) => MaterialApp(
  theme: buildShioriTheme(
    brightness: Brightness.dark,
    colors: FlexColor.schemesList[2].dark,
    tintSurfaces: false,
    blendLevel: 10,
    density: ShioriDensity.desktop,
  ),
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomRight,
      child: Builder(builder: button),
    ),
  ),
);

List<SettingsEntry> _entries(int count) => [
  for (var i = 0; i < count; i++)
    SettingsEntry(
      label: 'Entry $i',
      icon: Icons.tune,
      contentBuilder: (_) => const SizedBox(),
    ),
];

void main() {
  testWidgets('the desktop menu draws its icons at full strength and lets a '
      'screen reader reach each control', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () => showDesktopPlayerSettingsMenu(
            context,
            title: 'Settings',
            entries: _entries(1),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final close = find.byTooltip(
      const DefaultMaterialLocalizations().closeButtonTooltip,
    );
    expect(close, findsOneWidget);
    final icon = find.descendant(of: close, matching: find.byType(Icon));
    expect(IconTheme.of(tester.element(icon)).opacity ?? 1, 1);

    // Its own node, not merged into one disabled menu item.
    final node = tester.getSemantics(close).getSemanticsData();
    expect(node.label, isNot(contains('Entry 0')));
    expect(node.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('the landscape panel ends above the keyboard', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        (context) => TextButton(
          onPressed: () => showUnifiedPlayerSettings<void>(
            context,
            title: 'Settings',
            entries: _entries(20),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pumpAndSettle();

    // Nothing overflows, and the list scrolls in what the keyboard leaves.
    expect(tester.takeException(), isNull);
    final list = find.descendant(
      of: find.byType(SettingsDrilldown),
      matching: find.byType(SingleChildScrollView),
    );
    expect(tester.getRect(list).bottom, lessThanOrEqualTo(190));
  });
}
