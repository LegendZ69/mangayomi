import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/more/settings/sync/device_sync/pairing_invite_dialog.dart';
import 'package:mangayomi/services/sync_host/sync_host_controller.dart';
import 'package:mangayomi_sync/mangayomi_sync.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// A running host that hands out an invite and takes it back, with no
/// network, engine or keychain behind it.
class _FakeHost extends SyncHostController {
  @override
  SyncHostState build() => const SyncHostState(running: true);

  @override
  Future<PairingInvite?> openPairing() async {
    const invite = PairingInvite(
      addresses: ['https://192.168.1.2:4000'],
      fingerprint: 'ab',
      code: '123456',
    );
    state = state.copyWith(invite: invite);
    return invite;
  }

  @override
  void closePairing() {
    state = state.copyWith(clearInvite: true, clearPending: true);
  }
}

void main() {
  /// The invite opened from a page pushed over a home page, as Device sync
  /// is pushed over Syncing.
  Future<_FakeHost> openInvite(WidgetTester tester) async {
    late _FakeHost host;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncHostControllerProvider.overrideWith(() => host = _FakeHost()),
        ],
        child: MaterialApp(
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
          home: const Scaffold(body: Text('home')),
        ),
      ),
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => Consumer(
          builder: (context, ref, _) => Scaffold(
            body: TextButton(
              onPressed: () => showPairingInvite(context, ref),
              child: const Text('add device'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('add device'));
    await tester.pumpAndSettle();
    expect(find.byType(InviteQrCode), findsOneWidget);
    return host;
  }

  testWidgets('cancelling the invite leaves the page that opened it', (
    tester,
  ) async {
    await openInvite(tester);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(InviteQrCode), findsNothing);
    expect(find.text('add device'), findsOneWidget);
    expect(find.text('home', skipOffstage: false), findsOneWidget);
  });

  testWidgets('a spent invite closes the dialog, and only the dialog', (
    tester,
  ) async {
    final host = await openInvite(tester);

    // A device let in: the host takes the invite back while it is shown.
    host.state = host.state.copyWith(clearInvite: true);
    await tester.pumpAndSettle();

    expect(find.byType(InviteQrCode), findsNothing);
    expect(find.text('add device'), findsOneWidget);
  });
}
