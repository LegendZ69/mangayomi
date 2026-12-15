import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/modules/more/about/providers/download_file_screen.dart';
import 'package:mangayomi/modules/more/about/providers/get_package_info.dart';
import 'package:mangayomi/modules/more/about/providers/logs_state.dart';
import 'package:mangayomi/modules/more/about/widgets/update_repo_pickers.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/external_browser.dart';
import 'package:mangayomi/utils/app_build_info.dart';
import 'package:mangayomi/utils/constant.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/share.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:share_plus/share_plus.dart';
import 'package:shiori/shiori.dart';

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final checkForUpdates = ref.watch(checkForAppUpdatesProvider);
    final enableLogs = ref.watch(logsStateProvider);
    final repoSlug = ref.watch(updateRepositoryProvider);
    final branch = ref.watch(updateBranchProvider);
    final channel = ref.watch(updateChannelProvider);
    final buildSnapshot = ref.watch(currentBuildInfoProvider).asData?.value;
    final repoSpec = GitHubRepoSpec.resolve(repoSlug, branch: branch);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.about)),
      body: ref
          .watch(getPackageInfoProvider)
          .when(
            data: (data) {
              final commitSha =
                  buildSnapshot?.commitSha ??
                  AppBuildInfo.effectiveInstalledCommit(
                    appVersion: data.version,
                  );
              return ListView(
                padding: tvPageInsets,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: ShioriSpace.s32,
                    ),
                    child: Column(
                      spacing: ShioriSpace.s8,
                      children: [
                        Image.asset(
                          appIconAssets[2],
                          color: context.shiori.color.fg,
                          fit: BoxFit.cover,
                          height: 88,
                        ),
                        Text(
                          l10n.beta_version(data.version),
                          style: context.shiori.caption,
                        ),
                        if (commitSha != null)
                          Text(
                            '${l10n.update_current_commit}: ${AppBuildInfo.shortSha(commitSha)}',
                            style: context.shiori.caption.copyWith(
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                      ],
                    ),
                  ),
                  ShioriSettingsGroup(
                    title: l10n.updates,
                    children: [
                      ShioriSwitchRow(
                        autofocus: isTv,
                        title: l10n.check_for_app_updates,
                        value: checkForUpdates,
                        onChanged: (v) => ref
                            .read(checkForAppUpdatesProvider.notifier)
                            .set(v),
                      ),
                      ShioriValueRow<String>(
                        icon: Symbols.source_rounded,
                        title: l10n.update_repository,
                        value: repoSlug,
                        options: buildUpdateRepoChoices(l10n, repoSlug),
                        onChanged: (selected) => applyUpdateRepoSelection(
                          context,
                          ref,
                          currentSlug: repoSlug,
                          selected: selected,
                        ),
                      ),
                      ShioriValueRow<String>(
                        icon: Symbols.commit_rounded,
                        title: l10n.update_branch,
                        value: branch,
                        options: buildUpdateBranchChoices(l10n, branch),
                        onChanged: (selected) => applyUpdateBranchSelection(
                          context,
                          ref,
                          currentBranch: branch,
                          selected: selected,
                        ),
                      ),
                      ShioriValueRow<AppUpdateChannel>(
                        icon: Symbols.tune_rounded,
                        title: l10n.update_channel,
                        value: channel,
                        options: [
                          ShioriChoice(
                            AppUpdateChannel.releases,
                            l10n.update_channel_releases,
                          ),
                          ShioriChoice(
                            AppUpdateChannel.preReleases,
                            l10n.update_channel_pre_releases,
                          ),
                          ShioriChoice(
                            AppUpdateChannel.latestCommit,
                            l10n.update_channel_latest_commits,
                          ),
                        ],
                        onChanged: (next) =>
                            ref.read(updateChannelProvider.notifier).set(next),
                      ),
                      ShioriSettingRow(
                        icon: Symbols.system_update_rounded,
                        title: l10n.check_for_update,
                        onTap: () => _checkNow(context, repoSpec, channel),
                      ),
                      ShioriSettingRow(
                        icon: Symbols.find_in_page_rounded,
                        title: l10n.check_for_latest_commit,
                        subtitle: '$repoSlug · $branch',
                        onTap: () => _checkLatestCommitNow(context, repoSpec),
                      ),
                      ShioriSettingRow(
                        icon: Symbols.history_rounded,
                        title: l10n.version_history,
                        subtitle: l10n.version_history_subtitle,
                        trailing: const Icon(Symbols.chevron_forward_rounded),
                        onTap: () => context.push('/versionHistory'),
                      ),
                    ],
                  ),
                  ShioriSettingsGroup(
                    title: l10n.group_diagnostics,
                    children: [
                      const _ErrorReportsRow(),
                      ShioriSwitchRow(
                        title: l10n.logs_on,
                        value: enableLogs,
                        onChanged: (value) async {
                          ref.read(logsStateProvider.notifier).set(value);
                          if (value) {
                            await AppLogger.init(enabled: true);
                          } else {
                            await AppLogger.dispose();
                          }
                        },
                      ),
                      if (enableLogs)
                        ShioriSettingRow(
                          icon: Symbols.share_rounded,
                          title: l10n.share_app_logs,
                          onTap: () => _shareLogs(context),
                        ),
                    ],
                  ),
                  ShioriSettingsGroup(
                    children: [
                      ShioriSettingRow(
                        icon: Symbols.gavel_rounded,
                        title: l10n.open_source_licenses,
                        subtitle: l10n.open_source_licenses_subtitle,
                        onTap: () => context.push('/openSourceLicenses'),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'GitHub',
                        onPressed: () => _launchInBrowser(
                          context,
                          Uri.parse(repoSpec.htmlUrl),
                        ),
                        icon: const FaIcon(FontAwesomeIcons.github),
                      ),
                      IconButton(
                        tooltip: 'Discord',
                        onPressed: () => _launchInBrowser(
                          context,
                          Uri.parse('https://discord.com/invite/EjfBuYahsP'),
                        ),
                        icon: const FaIcon(FontAwesomeIcons.discord),
                      ),
                    ],
                  ),
                  const SizedBox(height: ShioriSpace.s24),
                ],
              );
            },
            error: (error, stackTrace) => ErrorState(detail: '$error'),
            loading: () => const ShioriLoading(),
          ),
    );
  }

  Future<void> _checkNow(
    BuildContext context,
    GitHubRepoSpec repo,
    AppUpdateChannel channel,
  ) async {
    final l10n = context.l10n;
    final localeTag = currentLocale(context).toLanguageTag();
    botToast(l10n.searching_for_updates, second: 2);
    try {
      final updateInfo = await performManualUpdateCheck(
        repo: repo,
        channel: channel,
      );
      if (updateInfo == null) {
        botToast(l10n.no_new_updates_available, second: 2);
        return;
      }
      botToast(
        updateInfo.isCommitUpdate
            ? l10n.new_commit_available
            : l10n.new_update_available,
        second: 2,
      );
      await Future.delayed(const Duration(seconds: 1));
      if (context.mounted) {
        showUpdateDialog(context, updateInfo);
      }
    } catch (error) {
      // Offline, missing repo/branch, or over GitHub's rate limit: not up to date.
      botToast(
        describeGitHubUpdateError(
          l10n,
          error,
          repo: repo,
          fallback: l10n.update_check_failed,
          localeTag: localeTag,
        ),
        second: 4,
      );
    }
  }

  Future<void> _checkLatestCommitNow(
    BuildContext context,
    GitHubRepoSpec repo,
  ) async {
    final l10n = context.l10n;
    final localeTag = currentLocale(context).toLanguageTag();
    botToast(l10n.checking_for_latest_commit, second: 2);
    try {
      final commitUpdate = await performManualCommitCheck(repo: repo);
      if (commitUpdate == null) {
        botToast(l10n.no_new_commits_available, second: 2);
        return;
      }
      botToast(l10n.new_commit_available, second: 2);
      await Future.delayed(const Duration(seconds: 1));
      if (context.mounted) {
        showUpdateDialog(context, commitUpdate);
      }
    } catch (error) {
      botToast(
        describeGitHubUpdateError(
          l10n,
          error,
          repo: repo,
          fallback: l10n.commit_check_failed,
          localeTag: localeTag,
        ),
        second: 4,
      );
    }
  }

  Future<void> _shareLogs(BuildContext context) async {
    final noLogs = context.l10n.no_app_logs;
    final directory = await StorageProvider().getDefaultDirectory();
    final file = File(path.join(directory!.path, 'logs.txt'));
    if (!await file.exists()) {
      botToast(noLogs);
      return;
    }
    if (!context.mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    await shareOrCopy(
      ShareParams(
        files: [XFile(file.path)],
        text: "log.txt",
        sharePositionOrigin: box!.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }
}

/// Says so when the link does not open. It used to throw, uncaught, and the
/// zone handler filed that in Error reports as a fault of the app.
Future<void> _launchInBrowser(BuildContext context, Uri url) async {
  final message = context.l10n.could_not_launch_url('$url');
  if (!await ExternalBrowser.open(url.toString())) {
    botToast(message, second: 3);
  }
}

/// The way to Error reports, with how many there are. Counted again on the
/// way back: the list is not a provider, and clearing it there left the old
/// count here.
class _ErrorReportsRow extends StatefulWidget {
  const _ErrorReportsRow();

  @override
  State<_ErrorReportsRow> createState() => _ErrorReportsRowState();
}

class _ErrorReportsRowState extends State<_ErrorReportsRow> {
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ShioriSettingRow(
      icon: Symbols.bug_report_rounded,
      title: l10n.error_reports,
      subtitle: l10n.error_reports_subtitle,
      trailing: ShioriBadge(CrashReports.reports.length),
      onTap: () async {
        await context.push('/errorReports');
        if (mounted) setState(() {});
      },
    );
  }
}
