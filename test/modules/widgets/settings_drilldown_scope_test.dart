import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/widgets/settings/settings_drilldown.dart';

/// Picking an option in a section goes back to the settings home, or closes
/// the settings when the section was opened on its own: the section finds
/// how through [SettingsDrilldownScope], so it has to be built under it.
void main() {
  Widget drilldown({int initialIndex = -1, VoidCallback? onClose}) {
    return MaterialApp(
      home: Scaffold(
        body: SettingsDrilldown(
          title: 'Settings',
          initialIndex: initialIndex,
          onClose: onClose ?? () {},
          entries: [
            SettingsEntry(
              label: 'Speed',
              icon: Icons.speed,
              // Full width, as a real section is: the home slides out in
              // the section's width.
              contentBuilder: (context) => SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () {
                    final scope = SettingsDrilldownScope.of(context)!;
                    scope.isDirectShortcut ? scope.close() : scope.goHome();
                  },
                  child: const Text('1.5x'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('an option picked from the full settings goes back home', (
    tester,
  ) async {
    await tester.pumpWidget(drilldown());
    await tester.tap(find.text('Speed'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('section-0')), findsOneWidget);

    await tester.tap(find.text('1.5x'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('home')), findsOneWidget);
    expect(find.byKey(const ValueKey('section-0')), findsNothing);
  });

  testWidgets('an option picked from a section opened on its own closes', (
    tester,
  ) async {
    var closed = false;
    await tester.pumpWidget(
      drilldown(initialIndex: 0, onClose: () => closed = true),
    );

    await tester.tap(find.text('1.5x'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(closed, isTrue);
  });
}
