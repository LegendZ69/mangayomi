import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/modules/more/about/version_history_screen.dart';
import 'package:material_ui/material_ui.dart';

class _FakeUpdateRepository extends UpdateRepository {
  @override
  String build() => 'LegendZ69/mangayomi';
}

class _FakeUpdateBranch extends UpdateBranch {
  @override
  String build() => 'better-mangayomi';
}

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required List<UpdateInfo> releases,
    required CommitHistorySnapshot commits,
    VersionHistoryTab initialTab = VersionHistoryTab.releases,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateRepositoryProvider.overrideWith(_FakeUpdateRepository.new),
          updateBranchProvider.overrideWith(_FakeUpdateBranch.new),
          currentBuildInfoProvider.overrideWith(
            (_) async => const AppBuildSnapshot(
              version: '0.9.96',
              buildNumber: '129',
              commitSha: '1111111111111111111111111111111111111111',
              branch: 'better-mangayomi',
            ),
          ),
          versionReleasesProvider.overrideWith((_) async => releases),
          versionCommitsProvider.overrideWith((_) async => commits),
        ],
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: VersionHistoryScreen(initialTab: initialTab),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(VersionHistoryScreen)))!;

  final sampleReleases = [
    UpdateInfo(
      version: '0.9.97',
      notes: '* feat(ui): add version history',
      pageUrl: 'https://github.com/LegendZ69/mangayomi/releases/tag/v0.9.97',
      publishedAt: DateTime(2026, 12, 5),
      assets: const [
        UpdateAsset('https://example.org/Mangayomi-v0.9.97-macos.dmg', size: 50000000),
      ],
    ),
    UpdateInfo(
      version: '0.9.96',
      notes: '* fix(reader): smoother zoom',
      pageUrl: 'https://github.com/LegendZ69/mangayomi/releases/tag/v0.9.96',
      publishedAt: DateTime(2026, 11, 18),
    ),
  ];

  final sampleCommits = CommitHistorySnapshot(
    repository: const GitHubRepoSpec(
      owner: 'LegendZ69',
      repo: 'mangayomi',
      branch: 'better-mangayomi',
    ),
    currentCommitSha: '1111111111111111111111111111111111111111',
    comparison: CommitComparison(
      baseSha: '1111111111111111111111111111111111111111',
      headSha: '2222222222222222222222222222222222222222',
      aheadBy: 1,
      status: 'ahead',
      compareUrl: 'https://github.com/LegendZ69/mangayomi/compare/1111111...2222222',
      commits: [
        CommitInfo(
          sha: '2222222222222222222222222222222222222222',
          message: 'Add desktop updater\n\nSupports DMG and AppImage.',
          authorName: 'LegendZ69',
          date: DateTime(2026, 12, 7),
          url: 'https://github.com/LegendZ69/mangayomi/commit/2222222',
        ),
      ],
    ),
    commits: [
      CommitInfo(
        sha: '2222222222222222222222222222222222222222',
        message: 'Add desktop updater\n\nSupports DMG and AppImage.',
        authorName: 'LegendZ69',
        date: DateTime(2026, 12, 7),
        url: 'https://github.com/LegendZ69/mangayomi/commit/2222222',
      ),
      CommitInfo(
        sha: '1111111111111111111111111111111111111111',
        message: 'Release v0.9.96',
        authorName: 'kodjodevf',
        date: DateTime(2026, 11, 18),
        url: 'https://github.com/LegendZ69/mangayomi/commit/1111111',
      ),
    ],
  );

  testWidgets('renders releases with Current and Latest badges and switches to Commits', (
    tester,
  ) async {
    await pump(tester, releases: sampleReleases, commits: sampleCommits);

    expect(find.text('v0.9.97'), findsOneWidget);
    expect(find.text('v0.9.96'), findsOneWidget);
    expect(find.text(l10n(tester).version_history_latest_badge), findsOneWidget);
    expect(find.text(l10n(tester).version_history_current_badge), findsOneWidget);
    expect(find.textContaining('Add version history', findRichText: true), findsOneWidget);

    await tester.tap(find.text(l10n(tester).version_history_commits));
    await tester.pumpAndSettle();

    expect(find.text('Add desktop updater'), findsOneWidget);
    expect(find.text('Release v0.9.96'), findsOneWidget);
    expect(find.text(l10n(tester).version_history_ahead_badge), findsOneWidget);
    expect(find.text(l10n(tester).version_history_current_badge), findsOneWidget);
  });

  testWidgets('tapping a commit opens details dialog and copies SHA', (tester) async {
    final copied = <String?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String?);
      }
      return null;
    });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await pump(
      tester,
      releases: const [],
      commits: sampleCommits,
      initialTab: VersionHistoryTab.commits,
    );

    await tester.tap(find.text('Add desktop updater'));
    await tester.pumpAndSettle();

    expect(find.text('Supports DMG and AppImage.'), findsOneWidget);
    await tester.tap(find.text(l10n(tester).version_history_copy_sha));
    await tester.pump();
    expect(copied, ['2222222222222222222222222222222222222222']);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('empty releases state offers direct jump to Commits tab', (tester) async {
    await pump(tester, releases: const [], commits: sampleCommits);

    expect(find.text(l10n(tester).version_history_no_releases), findsOneWidget);
    await tester.tap(find.text(l10n(tester).version_history_commits).last);
    await tester.pumpAndSettle();
    expect(find.text('Add desktop updater'), findsOneWidget);
  });

  testWidgets('404 on Commits tab explains missing repo/branch and offers Change repository', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateRepositoryProvider.overrideWith(_FakeUpdateRepository.new),
          updateBranchProvider.overrideWith(_FakeUpdateBranch.new),
          currentBuildInfoProvider.overrideWith(
            (_) async => const AppBuildSnapshot(version: '0.9.96', buildNumber: '129'),
          ),
          versionReleasesProvider.overrideWith((_) async => const []),
          versionCommitsProvider.overrideWith(
            (_) => Future<CommitHistorySnapshot>.error(
              GitHubApiException(
                'GitHub API request failed (404): Not Found',
                statusCode: 404,
                apiMessage: 'Not Found',
                uri: Uri.parse(
                  'https://api.github.com/repos/LegendZ69/mangayomi/commits?sha=better-mangayomi',
                ),
              ),
            ),
          ),
        ],
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const VersionHistoryScreen(initialTab: VersionHistoryTab.commits),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        l10n(tester).update_error_repo_or_branch_not_found(
          'LegendZ69/mangayomi',
          'better-mangayomi',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n(tester).update_change_repository), findsOneWidget);
  });

  testWidgets('422 on Commits tab explains missing branch and offers Change branch', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateRepositoryProvider.overrideWith(_FakeUpdateRepository.new),
          updateBranchProvider.overrideWith(_FakeUpdateBranch.new),
          currentBuildInfoProvider.overrideWith(
            (_) async => const AppBuildSnapshot(version: '0.9.96', buildNumber: '129'),
          ),
          versionReleasesProvider.overrideWith((_) async => const []),
          versionCommitsProvider.overrideWith(
            (_) => Future<CommitHistorySnapshot>.error(
              GitHubApiException(
                'GitHub API request failed (422): No commit found for SHA: better-mangayomi',
                statusCode: 422,
                apiMessage: 'No commit found for SHA: better-mangayomi',
              ),
            ),
          ),
        ],
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const VersionHistoryScreen(initialTab: VersionHistoryTab.commits),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        l10n(tester).update_error_branch_not_found(
          'LegendZ69/mangayomi',
          'better-mangayomi',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n(tester).update_change_branch), findsOneWidget);
  });

  testWidgets('403 rate limit on Releases tab explains the rate limit clearly', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateRepositoryProvider.overrideWith(_FakeUpdateRepository.new),
          updateBranchProvider.overrideWith(_FakeUpdateBranch.new),
          currentBuildInfoProvider.overrideWith(
            (_) async => const AppBuildSnapshot(version: '0.9.96', buildNumber: '129'),
          ),
          versionReleasesProvider.overrideWith(
            (_) => Future<List<UpdateInfo>>.error(
              GitHubApiException(
                'GitHub API request failed (403): API rate limit exceeded',
                statusCode: 403,
                isRateLimited: true,
                apiMessage: 'API rate limit exceeded',
              ),
            ),
          ),
          versionCommitsProvider.overrideWith((_) async => sampleCommits),
        ],
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const VersionHistoryScreen(initialTab: VersionHistoryTab.releases),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n(tester).update_error_rate_limited), findsOneWidget);
  });
}
