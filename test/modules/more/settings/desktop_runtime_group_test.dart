import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/widgets/desktop_runtime_group.dart';
import 'package:mangayomi/services/extension_server_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

const _jar = '/opt/mangayomi/MExtensionServer-1.4.2.jar';

ExtensionServerStatus _running({
  ExtensionServerOwner owner = ExtensionServerOwner.thisSession,
  bool jarChanged = false,
}) => ExtensionServerStatus(
  running: true,
  port: 53211,
  owner: owner,
  startedAt: owner == ExtensionServerOwner.external
      ? null
      : DateTime(2026, 11, 18, 12, 3),
  jarPath: owner == ExtensionServerOwner.external ? null : _jar,
  jarChanged: jarChanged,
);

void main() {
  var restarts = 0;
  var toggles = 0;

  setUp(() {
    restarts = 0;
    toggles = 0;
  });

  Future<void> pumpGroup(
    WidgetTester tester,
    ExtensionServerStatus status, {
    bool busy = false,
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      theme: buildShioriTheme(
        brightness: Brightness.dark,
        colors: FlexColor.schemesList[2].dark,
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.phone,
      ),
      // A day of 24 hours, so the time reads the same wherever this runs.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
      home: Scaffold(
        body: ListView(
          children: [
            DesktopRuntimeGroup(
              status: status,
              busy: busy,
              onRestart: () => restarts++,
              onToggle: () => toggles++,
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('a running server shows its port, its start and its file, '
      'with Restart and Stop', (tester) async {
    await pumpGroup(tester, _running());

    // The group's label is drawn in capitals.
    expect(find.text('RUNTIME STATUS'), findsOneWidget);
    expect(find.text('Running on port 53211'), findsOneWidget);
    expect(
      find.text('Started 12:03 · MExtensionServer-1.4.2.jar'),
      findsOneWidget,
    );
    expect(find.byIcon(Symbols.check_circle_rounded), findsOneWidget);
    expect(find.text('Start server'), findsNothing);

    await tester.tap(find.text('Restart server'));
    await tester.tap(find.text('Stop server'));

    expect(restarts, 1);
    expect(toggles, 1);
  });

  testWidgets('a stopped server offers only to start', (tester) async {
    await pumpGroup(tester, ExtensionServerStatus.stopped);

    expect(find.text('Not running'), findsOneWidget);
    expect(find.byIcon(Symbols.error_rounded), findsOneWidget);
    expect(find.text('Restart server'), findsNothing);
    expect(find.text('Stop server'), findsNothing);

    await tester.tap(find.text('Start server'));

    expect(toggles, 1);
    expect(restarts, 0);
  });

  testWidgets('a changed server file is said in the row, before the start '
      'time', (tester) async {
    await pumpGroup(tester, _running(jarChanged: true));

    expect(
      find.text(
        'The server file changed after this server started. '
        'Restart to use it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Started'), findsNothing);
    expect(find.text('Restart server'), findsOneWidget);
  });

  testWidgets('a leftover says so and can be stopped', (tester) async {
    await pumpGroup(
      tester,
      _running(owner: ExtensionServerOwner.earlierSession),
    );

    expect(find.text('Left over from an earlier session'), findsOneWidget);
    expect(find.text('Stop server'), findsOneWidget);
  });

  testWidgets('a server the app did not start has no Stop and no '
      'Restart', (tester) async {
    await pumpGroup(tester, _running(owner: ExtensionServerOwner.external));

    expect(find.text('Running on port 53211'), findsOneWidget);
    expect(find.text('Not started by Mangayomi'), findsOneWidget);
    expect(find.text('Stop server'), findsNothing);
    expect(find.text('Start server'), findsNothing);
    // Restart would put a local server's address in place of the one the
    // user entered for theirs.
    expect(find.text('Restart server'), findsNothing);
  });

  testWidgets('while busy the rows do nothing and a loader stands in for '
      'the state', (tester) async {
    await pumpGroup(tester, _running(), busy: true);

    expect(find.byType(ShioriLoading), findsOneWidget);
    expect(find.byIcon(Symbols.check_circle_rounded), findsNothing);

    await tester.tap(find.text('Restart server'));
    await tester.tap(find.text('Stop server'));

    expect(restarts, 0);
    expect(toggles, 0);
  });
}
