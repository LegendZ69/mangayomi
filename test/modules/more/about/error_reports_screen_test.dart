import 'package:bot_toast/bot_toast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/more/about/error_reports_screen.dart';
import 'package:mangayomi/services/crash_report.dart';

const _urlLauncher = MethodChannel('plugins.flutter.io/url_launcher');

void main() {
  late List<String> clipboard;

  setUp(() {
    CrashReports.resetForTest();
    clipboard = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_urlLauncher, null);
    CrashReports.resetForTest();
  });

  /// Opens Error reports on one app fault and presses Report, with a browser
  /// that opens or does not.
  Future<CrashReport> report(
    WidgetTester tester, {
    required bool browserOpens,
  }) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _urlLauncher,
          (call) async => call.method == 'launch' ? browserOpens : null,
        );
    CrashReports.record(source: 'test', error: StateError('a broken state'));
    final fault = CrashReports.reports.single;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ErrorReportsScreen(),
        ),
      ),
    );
    await tester.tap(find.textContaining('a broken state'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ErrorReportsScreen)),
    )!;
    await tester.tap(find.text(l10n.error_reports_report));
    // The device is described by the platform: real calls, given real time.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    return fault;
  }

  testWidgets('a report whose browser never opened can be sent again', (
    tester,
  ) async {
    final fault = await report(tester, browserOpens: false);
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ErrorReportsScreen)),
    )!;

    expect(CrashReports.wasReported(fault), isFalse);
    expect(find.text(l10n.error_reports_report), findsOneWidget);
    // Where the link went is said, not left to guess.
    expect(clipboard.single, startsWith('https://github.com/'));
    expect(find.text(l10n.error_reports_link_copied), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('a report the browser opened is marked as sent', (tester) async {
    final fault = await report(tester, browserOpens: true);
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ErrorReportsScreen)),
    )!;

    expect(CrashReports.wasReported(fault), isTrue);
    expect(find.text(l10n.error_reports_already_reported), findsOneWidget);
    expect(clipboard, isEmpty);
  });

  testWidgets('expanding a multi-line or long report shows the full error text', (
    tester,
  ) async {
    CrashReports.record(
      source: 'updateMangaDetail',
      error: 'Encoded site payload not found\nSource: Nicomanga (ja, mihon)',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ErrorReportsScreen(),
        ),
      ),
    );
    await tester.tap(find.textContaining('Encoded site payload not found'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Source: Nicomanga (ja, mihon)'), findsOneWidget);
  });
}
