import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/more/data_and_storage/widgets/rollback_last_change_tile.dart';
import 'package:mangayomi/router/router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the import toast\'s roll back, tapped after its screen is '
      'gone, points to the row instead of throwing', (tester) async {
    late BuildContext screenContext;
    late WidgetRef screenRef;
    Widget app(Widget home) => ProviderScope(
      child: MaterialApp(
        navigatorKey: navigatorKey,
        builder: BotToastInit(),
        navigatorObservers: [BotToastNavigatorObserver()],
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );
    await tester.pumpWidget(
      app(
        Consumer(
          builder: (context, ref, _) {
            screenContext = context;
            screenRef = ref;
            return const SizedBox();
          },
        ),
      ),
    );
    // The restoring screen is replaced, as the first-run screen is once a
    // restore finishes it, while the toast's 8 s run.
    await tester.pumpWidget(app(const Scaffold(body: SizedBox.expand())));
    expect(screenContext.mounted, isFalse);

    await offerLibraryRollback(screenContext, screenRef, '/snapshot.backup');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(tester.takeException(), isNull);
    expect(
      find.text('To roll back, use Roll back last change in Data and storage.'),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });
}
