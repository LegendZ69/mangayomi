import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/browse/widgets/extension_server_warning_banner.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/services/m_extension_server.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// The address the server check refuses without a request: "nothing set".
class _NoServer extends AndroidProxyServerState {
  @override
  String build() => 'http://127.0.0.1:0';
}

const _notRunning =
    'The extension server is not running, so Mihon extensions cannot load.';

void main() {
  tearDown(
    () => MExtensionServerPlatform.phase.value = ExtensionServerPhase.unknown,
  );

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool installed = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isExtensionServerInstalledStreamProvider.overrideWith(
            (ref) => Stream.value(installed),
          ),
          androidProxyServerStateProvider.overrideWith(_NoServer.new),
        ],
        child: MaterialApp(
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
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  group('the banner in Browse', () {
    testWidgets('offers to start a server that is installed but down', (
      tester,
    ) async {
      MExtensionServerPlatform.phase.value = ExtensionServerPhase.stopped;

      await pump(tester, const ExtensionServerWarningBanner());

      expect(find.text(_notRunning), findsOneWidget);
      expect(find.text('Start server'), findsOneWidget);
      expect(find.text('Download'), findsNothing);
    });

    testWidgets('says nothing while the server runs, starts, or has not '
        'been tried yet', (tester) async {
      for (final phase in [
        ExtensionServerPhase.running,
        ExtensionServerPhase.starting,
        ExtensionServerPhase.unknown,
      ]) {
        MExtensionServerPlatform.phase.value = phase;

        await pump(tester, const ExtensionServerWarningBanner());

        expect(find.text(_notRunning), findsNothing, reason: '$phase');
        expect(find.byType(ShioriButton), findsNothing, reason: '$phase');
      }
    });

    testWidgets('appears when the server goes down under it', (tester) async {
      MExtensionServerPlatform.phase.value = ExtensionServerPhase.running;
      await pump(tester, const ExtensionServerWarningBanner());
      expect(find.text('Start server'), findsNothing);

      MExtensionServerPlatform.phase.value = ExtensionServerPhase.stopped;
      await tester.pump();

      expect(find.text('Start server'), findsOneWidget);
    });

    testWidgets('still leads to the download when the files are missing', (
      tester,
    ) async {
      MExtensionServerPlatform.phase.value = ExtensionServerPhase.stopped;

      await pump(
        tester,
        const ExtensionServerWarningBanner(),
        installed: false,
      );

      expect(find.text('Download'), findsOneWidget);
      expect(find.text('Start server'), findsNothing);
      expect(find.text(_notRunning), findsNothing);
    });
  }, skip: isDesktop ? false : 'the banner is desktop only');

  // Desktop only, like the phase it reads.
  testWidgets('a failed Mihon source asks the server once, and is told it is '
      'down', (tester) async {
    // What the app believed before the source failed.
    MExtensionServerPlatform.phase.value = ExtensionServerPhase.running;

    await pump(
      tester,
      ExtensionServerDownBuilder(
        builder: (context, serverDown) => Text(serverDown ? 'down' : 'up'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('down'), findsOneWidget);
  }, skip: !isDesktop);
}
