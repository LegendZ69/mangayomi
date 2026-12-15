import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/router/router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

Widget _host(Widget child) => MaterialApp(
  navigatorKey: navigatorKey,
  theme: buildShioriTheme(
    brightness: Brightness.light,
    colors: FlexColor.schemesList[2].light,
    tintSurfaces: false,
    blendLevel: 10,
    density: ShioriDensity.phone,
  ),
  builder: BotToastInit(),
  navigatorObservers: [BotToastNavigatorObserver()],
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  // Every line its own, so a cut at four lines is plain to count.
  final longDetail = List.generate(12, (i) => 'at frame $i').join('\n');

  testWidgets('Copy puts the whole cause on the clipboard', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      _host(ErrorState(detail: '  $longDetail\n', onRetry: () {})),
    );

    await tester.tap(find.widgetWithText(ShioriButton, 'Copy'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(copied, longDetail);
    expect(find.text('Error copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a long cause is cut at four lines, and whole after a tap', (
    tester,
  ) async {
    await tester.pumpWidget(_host(ErrorState(detail: longDetail)));
    Text detail() => tester.widget<Text>(find.text(longDetail));
    expect(detail().maxLines, 4);
    final cutHeight = tester.getSize(find.text(longDetail)).height;

    await tester.tap(find.text(longDetail));
    await tester.pump();
    expect(detail().maxLines, isNull);
    expect(
      tester.getSize(find.text(longDetail)).height,
      greaterThan(cutHeight),
    );

    await tester.tap(find.text(longDetail));
    await tester.pump();
    expect(detail().maxLines, 4);
  });

  testWidgets('a cause can be copied even with nothing to retry', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const ErrorState(detail: 'HTTP 500')));
    expect(find.widgetWithText(ShioriButton, 'Copy'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('without a cause there is nothing to copy', (tester) async {
    await tester.pumpWidget(_host(ErrorState(detail: '  ', onRetry: () {})));
    expect(find.text('Copy'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);

    await tester.pumpWidget(_host(const ErrorState()));
    expect(find.byType(ShioriButton), findsNothing);
  });

  testWidgets('the cause is a button for a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_host(const ErrorState(detail: 'HTTP 500')));
    expect(
      tester.getSemantics(find.text('HTTP 500')),
      matchesSemantics(
        label: 'HTTP 500',
        isButton: true,
        hasTapAction: true,
        hasExpandedState: true,
        isFocusable: true,
        hasFocusAction: true,
        onTapHint: 'Expand',
      ),
    );
    semantics.dispose();
  });
}
