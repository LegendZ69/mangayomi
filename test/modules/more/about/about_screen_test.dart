import 'package:bot_toast/bot_toast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/more/about/about_screen.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/modules/more/about/providers/get_package_info.dart';
import 'package:mangayomi/modules/more/about/providers/logs_state.dart';
import 'package:mangayomi/modules/more/about/version_history_screen.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori/shiori.dart';

/// The real notifiers read the settings from Isar.
class _FakeCheckForAppUpdates extends CheckForAppUpdates {
  @override
  bool build() => false;
}

class _FakeLogsState extends LogsState {
  @override
  bool build() => false;
}

class _FakeUpdateRepository extends UpdateRepository {
  @override
  String build() => 'kodjodevf/mangayomi';

  @override
  Future<void> set(String slug) async => state = slug;
}

class _FakeUpdateBranch extends UpdateBranch {
  @override
  String build() => 'main';

  @override
  Future<void> set(String branch) async => state = branch;
}

class _FakeUpdateChannel extends UpdateChannel {
  @override
  AppUpdateChannel build() => AppUpdateChannel.releases;

  @override
  Future<void> set(AppUpdateChannel channel) async => state = channel;
}

void main() {
  setUp(CrashReports.resetForTest);
  tearDown(CrashReports.resetForTest);

  Future<void> pump(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const AboutScreen()),
        GoRoute(
          path: '/versionHistory',
          builder: (_, _) => const VersionHistoryScreen(),
        ),
        // Stands in for Error reports: clears them, as its Clear does.
        GoRoute(
          path: '/errorReports',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () {
                CrashReports.clear();
                context.pop();
              },
              child: const Text('clear'),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          checkForAppUpdatesProvider.overrideWith(_FakeCheckForAppUpdates.new),
          logsStateProvider.overrideWith(_FakeLogsState.new),
          updateRepositoryProvider.overrideWith(_FakeUpdateRepository.new),
          updateBranchProvider.overrideWith(_FakeUpdateBranch.new),
          updateChannelProvider.overrideWith(_FakeUpdateChannel.new),
          currentBuildInfoProvider.overrideWith(
            (_) async => const AppBuildSnapshot(
              version: '1.0.0',
              buildNumber: '1',
              commitSha: '50df5bcb6bf2a645714b7ab2a036c8778b01eb39',
            ),
          ),
          versionReleasesProvider.overrideWith((_) async => const []),
          versionCommitsProvider.overrideWith(
            (_) async => const CommitHistorySnapshot(
              repository: GitHubRepoSpec(
                owner: 'kodjodevf',
                repo: 'mangayomi',
              ),
              commits: [],
            ),
          ),
          getPackageInfoProvider.overrideWith(
            (ref) async => PackageInfo(
              appName: 'Mangayomi',
              packageName: 'com.kodjodevf.mangayomi',
              version: '1.0.0',
              buildNumber: '1',
            ),
          ),
        ],
        child: MaterialApp.router(
          builder: BotToastInit(),
          routerConfig: router,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(AboutScreen)))!;

  testWidgets('the error count is taken again after the reports are cleared', (
    tester,
  ) async {
    CrashReports.record(source: 'test', error: StateError('one'));
    CrashReports.record(source: 'test', error: StateError('two'));
    await pump(tester);
    await tester.scrollUntilVisible(
      find.text(l10n(tester).error_reports),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text(l10n(tester).error_reports));
    await tester.pumpAndSettle();
    final row = find.ancestor(
      of: find.text(l10n(tester).error_reports),
      matching: find.byType(ShioriSettingRow),
    );
    expect(
      find.descendant(of: row, matching: find.byType(ShioriBadge)),
      findsOneWidget,
    );
    expect(find.descendant(of: row, matching: find.text('2')), findsOneWidget);

    await tester.tap(find.text(l10n(tester).error_reports));
    await tester.pumpAndSettle();
    await tester.tap(find.text('clear'));
    await tester.pumpAndSettle();

    expect(find.descendant(of: row, matching: find.text('2')), findsNothing);
  });

  testWidgets('a link that will not open is said so, not filed as a fault', (
    tester,
  ) async {
    // No browser to open it.
    const urlLauncher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(urlLauncher, (_) async => false);
    addTearDown(() => messenger.setMockMethodCallHandler(urlLauncher, null));
    await pump(tester);
    await tester.scrollUntilVisible(
      find.byTooltip('GitHub'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byTooltip('GitHub'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('GitHub'));
    // The launch goes through the platform: real calls, given real time.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(CrashReports.reports, isEmpty);
    expect(
      find.text(
        l10n(tester)
            .could_not_launch_url('https://github.com/kodjodevf/mangayomi'),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('lets the user switch repository, branch, and open Version history', (
    tester,
  ) async {
    await pump(tester);

    expect(find.textContaining('50df5bc'), findsOneWidget);

    await tester.tap(find.text(l10n(tester).update_repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LegendZ69/mangayomi').last);
    await tester.pumpAndSettle();
    expect(find.text('LegendZ69/mangayomi'), findsOneWidget);

    await tester.tap(find.text(l10n(tester).update_channel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n(tester).update_channel_latest_commits));
    await tester.pumpAndSettle();
    expect(find.text(l10n(tester).update_channel_latest_commits), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text(l10n(tester).version_history),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n(tester).version_history));
    await tester.pumpAndSettle();
    expect(find.byType(VersionHistoryScreen), findsOneWidget);
  });
}
