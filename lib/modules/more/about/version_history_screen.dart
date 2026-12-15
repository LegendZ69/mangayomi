import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/modules/more/about/providers/download_file_screen.dart';
import 'package:mangayomi/modules/more/about/widgets/update_repo_pickers.dart';
import 'package:mangayomi/modules/more/about/widgets/version_history_cards.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/external_browser.dart';
import 'package:mangayomi/utils/app_build_info.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

enum VersionHistoryTab { releases, commits }

/// Displays GitHub releases (with formatted release notes and direct install)
/// and branch commits (with ahead count and current build marker).
class VersionHistoryScreen extends ConsumerStatefulWidget {
  const VersionHistoryScreen({
    super.key,
    this.initialTab = VersionHistoryTab.releases,
  });

  final VersionHistoryTab initialTab;

  @override
  ConsumerState<VersionHistoryScreen> createState() =>
      _VersionHistoryScreenState();
}

class _VersionHistoryScreenState extends ConsumerState<VersionHistoryScreen> {
  late VersionHistoryTab _tab = widget.initialTab;

  void _refresh() {
    ref.invalidate(versionReleasesProvider);
    ref.invalidate(versionCommitsProvider);
    ref.invalidate(currentBuildInfoProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final repoSlug = ref.watch(updateRepositoryProvider);
    final branch = ref.watch(updateBranchProvider);
    final repoSpec = GitHubRepoSpec.resolve(repoSlug, branch: branch);
    final buildInfo = ref.watch(currentBuildInfoProvider).asData?.value;
    final commitsAsync = ref.watch(versionCommitsProvider);
    final commitsAhead = commitsAsync.asData?.value.aheadCount ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.version_history),
        actions: [
          IconButton(
            tooltip: l10n.refresh,
            icon: const Icon(Symbols.refresh_rounded),
            onPressed: _refresh,
          ),
        ],
      ),
      body: Padding(
        padding: tvPageInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _RepoHeader(
              repoSlug: repoSlug,
              branch: branch,
              buildInfo: buildInfo,
              onTapRepo: () => showUpdateRepoSheet(context, ref, repoSlug),
              onTapBranch: () => showUpdateBranchSheet(context, ref, branch),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                ShioriSpace.s16,
                0,
                ShioriSpace.s16,
                ShioriSpace.s12,
              ),
              child: ShioriSegmentedControl<VersionHistoryTab>(
                selected: _tab,
                onSelected: (next) => setState(() => _tab = next),
                segments: [
                  ShioriSegment(
                    value: VersionHistoryTab.releases,
                    label: l10n.version_history_releases,
                    icon: Symbols.new_releases_rounded,
                  ),
                  ShioriSegment(
                    value: VersionHistoryTab.commits,
                    label: l10n.version_history_commits,
                    icon: Symbols.commit_rounded,
                    badge: commitsAhead,
                  ),
                ],
              ),
            ),
            Expanded(
              child: switch (_tab) {
                VersionHistoryTab.releases => _ReleasesTab(
                  repo: repoSpec,
                  installedVersion: buildInfo?.version ?? '',
                  onSwitchToCommits: () =>
                      setState(() => _tab = VersionHistoryTab.commits),
                  onChangeRepo: () => showUpdateRepoSheet(context, ref, repoSlug),
                ),
                VersionHistoryTab.commits => _CommitsTab(
                  repo: repoSpec,
                  installedVersion: buildInfo?.version ?? '',
                  onChangeRepo: () => showUpdateRepoSheet(context, ref, repoSlug),
                  onChangeBranch: () =>
                      showUpdateBranchSheet(context, ref, branch),
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _RepoHeader extends StatelessWidget {
  const _RepoHeader({
    required this.repoSlug,
    required this.branch,
    required this.buildInfo,
    required this.onTapRepo,
    required this.onTapBranch,
  });

  final String repoSlug;
  final String branch;
  final AppBuildSnapshot? buildInfo;
  final VoidCallback onTapRepo;
  final VoidCallback onTapBranch;

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    final buildLabel = [
      if (buildInfo != null) 'v${buildInfo!.version}',
      if (buildInfo?.shortCommitSha != null) buildInfo!.shortCommitSha!,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ShioriSpace.s16,
        ShioriSpace.s8,
        ShioriSpace.s16,
        ShioriSpace.s12,
      ),
      child: Wrap(
        spacing: ShioriSpace.s8,
        runSpacing: ShioriSpace.s8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _ChipButton(
            icon: Symbols.source_rounded,
            label: repoSlug,
            onTap: onTapRepo,
          ),
          _ChipButton(
            icon: Symbols.commit_rounded,
            label: branch,
            onTap: onTapBranch,
          ),
          if (buildLabel.isNotEmpty)
            Text(
              buildLabel,
              style: tokens.caption.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );
  }
}

class _ChipButton extends StatelessWidget {
  const _ChipButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    return Material(
      color: tokens.color.ink2,
      borderRadius: BorderRadius.circular(ShioriShape.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ShioriShape.pill),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ShioriSpace.s12,
            vertical: ShioriSpace.s4 + 2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: ShioriSpace.s4,
            children: [
              Icon(icon, size: 15, color: tokens.color.accentInk),
              Text(
                label,
                style: tokens.text.meta.copyWith(color: tokens.color.fg),
              ),
              Icon(
                Symbols.expand_more_rounded,
                size: 16,
                color: tokens.color.fgMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReleasesTab extends ConsumerWidget {
  const _ReleasesTab({
    required this.repo,
    required this.installedVersion,
    required this.onSwitchToCommits,
    required this.onChangeRepo,
  });

  final GitHubRepoSpec repo;
  final String installedVersion;
  final VoidCallback onSwitchToCommits;
  final VoidCallback onChangeRepo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final localeTag = currentLocale(context).toLanguageTag();
    return ref
        .watch(versionReleasesProvider)
        .when(
          loading: () => const ShioriLoading(),
          error: (error, _) {
            final isNotFound = error is GitHubApiException && error.isNotFound;
            return ErrorState(
              message: describeGitHubUpdateError(
                l10n,
                error,
                repo: repo,
                fallback: l10n.something_went_wrong,
                localeTag: localeTag,
                repoOnlyEndpoint: true,
              ),
              detail: '$error',
              onRetry: () => ref.invalidate(versionReleasesProvider),
              secondaryLabel: isNotFound ? l10n.update_change_repository : null,
              secondaryIcon: isNotFound ? Symbols.source_rounded : null,
              onSecondary: isNotFound ? onChangeRepo : null,
            );
          },
          data: (releases) {
            if (releases.isEmpty) {
              return ShioriEmptyState(
                icon: Symbols.history_rounded,
                title: l10n.version_history_no_releases,
                message: l10n.version_history_no_releases_hint,
                actionLabel: l10n.version_history_commits,
                onAction: onSwitchToCommits,
              );
            }
            final latestStable =
                releases.where((r) => !r.isPreRelease).firstOrNull ??
                releases.first;
            return ListView.separated(
              padding: EdgeInsets.fromLTRB(
                ShioriSpace.s16,
                0,
                ShioriSpace.s16,
                ShioriSpace.s24,
              ).add(pageBottomInsets(context)),
              itemCount: releases.length,
              separatorBuilder: (_, _) => const SizedBox(height: ShioriSpace.s12),
              itemBuilder: (context, index) {
                final release = releases[index];
                return VersionReleaseCard(
                  release: release,
                  installedVersion: installedVersion,
                  isLatest: release == latestStable,
                );
              },
            );
          },
        );
  }
}

class _CommitsTab extends ConsumerWidget {
  const _CommitsTab({
    required this.repo,
    required this.installedVersion,
    required this.onChangeRepo,
    required this.onChangeBranch,
  });

  final GitHubRepoSpec repo;
  final String installedVersion;
  final VoidCallback onChangeRepo;
  final VoidCallback onChangeBranch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final tokens = context.shiori;
    final localeTag = currentLocale(context).toLanguageTag();
    final branch = repo.branch;
    return ref
        .watch(versionCommitsProvider)
        .when(
          loading: () => const ShioriLoading(),
          error: (error, _) {
            final isBranchMissing =
                error is GitHubApiException && error.isBranchOrCommitNotFound;
            final isNotFound = error is GitHubApiException && error.isNotFound;
            return ErrorState(
              message: describeGitHubUpdateError(
                l10n,
                error,
                repo: repo,
                fallback: l10n.something_went_wrong,
                localeTag: localeTag,
              ),
              detail: '$error',
              onRetry: () => ref.invalidate(versionCommitsProvider),
              secondaryLabel: isBranchMissing
                  ? l10n.update_change_branch
                  : (isNotFound ? l10n.update_change_repository : null),
              secondaryIcon: isBranchMissing
                  ? Symbols.commit_rounded
                  : (isNotFound ? Symbols.source_rounded : null),
              onSecondary: isBranchMissing
                  ? onChangeBranch
                  : (isNotFound ? onChangeRepo : null),
            );
          },
          data: (snapshot) {
            if (snapshot.commits.isEmpty) {
              return ShioriEmptyState(
                icon: Symbols.commit_rounded,
                title: l10n.version_history_no_commits,
              );
            }
            final baseSha = snapshot.effectiveBaselineSha;
            final aheadShas = {
              for (final c in snapshot.comparison?.commits ?? const <CommitInfo>[])
                c.sha,
            };
            final summaryText = snapshot.hasNewerCommits
                ? l10n.version_history_ahead_summary(snapshot.aheadCount, branch)
                : l10n.version_history_up_to_date_summary(branch);

            return ListView.separated(
              padding: EdgeInsets.fromLTRB(
                ShioriSpace.s16,
                0,
                ShioriSpace.s16,
                ShioriSpace.s24,
              ).add(pageBottomInsets(context)),
              itemCount: snapshot.commits.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: ShioriSpace.s8),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Container(
                    padding: const EdgeInsets.all(ShioriSpace.s12),
                    decoration: BoxDecoration(
                      color: tokens.color.ink2,
                      borderRadius: BorderRadius.circular(ShioriShape.card),
                    ),
                    child: Row(
                      spacing: ShioriSpace.s12,
                      children: [
                        Icon(
                          snapshot.hasNewerCommits
                              ? Symbols.update_rounded
                              : Symbols.verified_rounded,
                          color: snapshot.hasNewerCommits
                              ? tokens.color.accentInk
                              : tokens.color.downloaded.foreground,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: ShioriSpace.s4,
                            children: [
                              Text(
                                summaryText,
                                style: tokens.text.row.copyWith(
                                  color: tokens.color.fg,
                                ),
                              ),
                              if (baseSha != null)
                                Text(
                                  '${l10n.update_current_commit}: ${AppBuildInfo.shortSha(baseSha)}',
                                  style: tokens.caption,
                                ),
                            ],
                          ),
                        ),
                        if (snapshot.hasNewerCommits &&
                            DesktopSourceUpdater.canBuildLocally())
                          ShioriButton(
                            icon: Symbols.system_update_rounded,
                            label: l10n.version_history_update,
                            onPressed: () {
                              final head = snapshot.commits.first;
                              showUpdateDialog(
                                context,
                                UpdateInfo(
                                  version: installedVersion,
                                  notes: '',
                                  pageUrl:
                                      snapshot.comparison?.compareUrl ??
                                      repo.branchUrl(),
                                  publishedAt: head.date,
                                  commitSha: head.sha,
                                  currentCommitSha: baseSha,
                                  repository: repo.slug,
                                  branch: repo.branch,
                                  commitsAhead: snapshot.aheadCount,
                                  commits:
                                      snapshot.comparison?.commits ??
                                      snapshot.commits.take(15).toList(),
                                  compareUrl:
                                      snapshot.comparison?.compareUrl ??
                                      repo.branchUrl(),
                                  isCommitUpdate: true,
                                ),
                              );
                            },
                          ),
                        if (snapshot.comparison?.compareUrl case final url?)
                          ShioriButton.quiet(
                            icon: Symbols.open_in_browser_rounded,
                            label: l10n.update_view_changes,
                            onPressed: () async {
                              if (!await ExternalBrowser.open(url)) {
                                if (context.mounted) {
                                  botToast(
                                    context.l10n.could_not_launch_url(url),
                                    second: 3,
                                  );
                                }
                              }
                            },
                          ),
                      ],
                    ),
                  );
                }
                final commit = snapshot.commits[index - 1];
                final isCurrent =
                    baseSha != null && _sameSha(commit.sha, baseSha);
                return VersionCommitTile(
                  commit: commit,
                  isCurrent: isCurrent,
                  isAhead: !isCurrent && aheadShas.contains(commit.sha),
                  repo: repo,
                  currentCommitSha: baseSha,
                  installedVersion: installedVersion,
                );
              },
            );
          },
        );
  }

  static bool _sameSha(String a, String b) {
    final left = a.toLowerCase();
    final right = b.toLowerCase();
    return left == right || left.startsWith(right) || right.startsWith(left);
  }
}
