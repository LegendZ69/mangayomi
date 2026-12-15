import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/modules/more/about/providers/download_file_screen.dart';
import 'package:mangayomi/modules/more/about/providers/release_notes.dart';
import 'package:mangayomi/modules/more/about/widgets/release_notes_view.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/external_browser.dart';
import 'package:mangayomi/services/fetch_sources_list.dart';
import 'package:mangayomi/utils/app_build_info.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Card displaying a GitHub release in Version History, with badges, formatted
/// notes, and direct in-app install/reinstall or browser link actions.
class VersionReleaseCard extends StatelessWidget {
  const VersionReleaseCard({
    super.key,
    required this.release,
    required this.installedVersion,
    required this.isLatest,
  });

  final UpdateInfo release;
  final String installedVersion;
  final bool isLatest;

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final cmp = installedVersion.isEmpty
        ? -1
        : compareVersions(installedVersion, release.version);
    final isCurrent = cmp == 0;
    final isNewer = cmp < 0;

    final localeTag = currentLocale(context).toLanguageTag();
    final publishedText = release.publishedAt != null
        ? DateFormat.yMMMd(localeTag).format(release.publishedAt!)
        : null;
    final sizeBytes = _platformAssetSize(release.assets);
    final metaParts = [
      ?publishedText,
      if (sizeBytes > 0) '${(sizeBytes / 1048576).round()} MB',
      if (release.commitSha != null) AppBuildInfo.shortSha(release.commitSha!),
    ];

    final canInstall =
        Platform.isAndroid || pickDesktopAsset(release.assets) != null;
    final installLabel = isNewer
        ? l10n.version_history_update
        : (isCurrent
              ? l10n.version_history_reinstall
              : l10n.version_history_install);

    final sections = parseReleaseNotes(release.notes);

    return Container(
      padding: const EdgeInsets.all(ShioriSpace.s16),
      decoration: BoxDecoration(
        color: tokens.color.ink1,
        borderRadius: BorderRadius.circular(ShioriShape.card),
        border: Border.all(
          color: isCurrent ? tokens.color.accentInk : tokens.color.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: ShioriSpace.s12,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: ShioriSpace.s4,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: ShioriSpace.s8,
                runSpacing: ShioriSpace.s4,
                children: [
                  Text(
                    'v${release.version}',
                    style: tokens.text.section.copyWith(
                      color: isCurrent ? tokens.color.accentInk : tokens.color.fg,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (isCurrent)
                    ShioriStatusChip(
                      kind: ShioriStatusKind.downloaded,
                      label: l10n.version_history_current_badge,
                    ),
                  if (isLatest && !isCurrent)
                    ShioriStatusChip(
                      kind: ShioriStatusKind.newChapter,
                      label: l10n.version_history_latest_badge,
                    ),
                  if (release.isPreRelease)
                    ShioriStatusChip(
                      kind: ShioriStatusKind.read,
                      label: l10n.update_pre_release,
                    ),
                ],
              ),
              if (metaParts.isNotEmpty)
                Text(metaParts.join(' · '), style: tokens.caption),
            ],
          ),
          ReleaseNotesView(sections: sections, selectable: false),
          Row(
            spacing: ShioriSpace.s8,
            children: [
              if (canInstall)
                ShioriButton(
                  icon: isNewer
                      ? Symbols.system_update_rounded
                      : Symbols.download_rounded,
                  label: installLabel,
                  onPressed: () => _handleInstall(
                    context,
                    confirmNeeded: !isNewer,
                    installLabel: installLabel,
                  ),
                ),
              if (release.pageUrl.isNotEmpty)
                ShioriButton.quiet(
                  icon: Symbols.open_in_browser_rounded,
                  label: l10n.version_history_view_on_github,
                  onPressed: () => _openUrl(context, release.pageUrl),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _handleInstall(
    BuildContext context, {
    required bool confirmNeeded,
    required String installLabel,
  }) async {
    final l10n = context.l10n;
    if (confirmNeeded && installedVersion.isNotEmpty) {
      final confirmed = await showShioriConfirm(
        context,
        title: l10n.version_history_reinstall_confirm_title(release.version),
        message: l10n.version_history_reinstall_confirm_message(
          installedVersion,
          release.version,
        ),
        confirmLabel: installLabel,
      );
      if (!confirmed || !context.mounted) return;
    }
    if (!context.mounted) return;
    await showUpdateDialog(
      context,
      release,
      actionLabelOverride: installLabel,
    );
  }

  static int _platformAssetSize(List<UpdateAsset> assets) {
    if (Platform.isAndroid) {
      return pickApk(assets, const [], tv: isTv)?.size ?? 0;
    }
    return pickDesktopAsset(assets)?.asset.size ?? 0;
  }
}

/// Row displaying a commit in Version History with current/new badges and tap
/// to inspect full message/SHA.
class VersionCommitTile extends StatelessWidget {
  const VersionCommitTile({
    super.key,
    required this.commit,
    required this.isCurrent,
    required this.isAhead,
    this.repo,
    this.currentCommitSha,
    this.installedVersion = '',
  });

  final CommitInfo commit;
  final bool isCurrent;
  final bool isAhead;
  final GitHubRepoSpec? repo;
  final String? currentCommitSha;
  final String installedVersion;

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final localeTag = currentLocale(context).toLanguageTag();
    final dateText = commit.date != null
        ? DateFormat.yMMMd(localeTag).add_Hm().format(commit.date!)
        : null;
    final meta = [commit.shortSha, commit.authorName, ?dateText].join(' · ');

    return Material(
      color: tokens.color.ink1,
      borderRadius: BorderRadius.circular(ShioriShape.card),
      child: ListTile(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShioriShape.card),
          side: BorderSide(
            color: isCurrent ? tokens.color.accentInk : tokens.color.hairline,
          ),
        ),
        title: Text(
          commit.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: tokens.text.row.copyWith(color: tokens.color.fg),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: ShioriSpace.s4),
          child: Text(meta, style: tokens.caption),
        ),
        trailing: isCurrent
            ? ShioriStatusChip(
                kind: ShioriStatusKind.downloaded,
                label: l10n.version_history_current_badge,
              )
            : (isAhead
                  ? ShioriStatusChip(
                      kind: ShioriStatusKind.newChapter,
                      label: l10n.version_history_ahead_badge,
                    )
                  : const Icon(Symbols.chevron_forward_rounded)),
        onTap: () => _showCommitDetails(context),
      ),
    );
  }

  void _showCommitDetails(BuildContext context) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final localeTag = currentLocale(context).toLanguageTag();
    final dateText = commit.date != null
        ? DateFormat.yMMMd(localeTag).add_Hm().format(commit.date!)
        : null;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => ShioriDialog(
        title: commit.shortSha,
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: ShioriSpace.s8,
            children: [
              Text(
                commit.title,
                style: tokens.text.section.copyWith(color: tokens.color.fg),
              ),
              Text(
                [commit.authorName, ?dateText].join(' · '),
                style: tokens.caption,
              ),
              if (commit.body.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(ShioriSpace.s12),
                  decoration: BoxDecoration(
                    color: tokens.color.ink2,
                    borderRadius: BorderRadius.circular(ShioriShape.card),
                  ),
                  child: SelectableText(
                    commit.body,
                    style: tokens.text.meta.copyWith(color: tokens.color.fg),
                  ),
                ),
              SelectableText(
                commit.sha,
                style: tokens.caption.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        actions: [
          ShioriButton.quiet(
            icon: Symbols.content_copy_rounded,
            label: l10n.version_history_copy_sha,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: commit.sha));
              botToast(l10n.version_history_commit_copied, second: 2);
            },
          ),
          if (commit.url.isNotEmpty)
            (!isCurrent &&
                    repo != null &&
                    DesktopSourceUpdater.canBuildLocally())
                ? ShioriButton.quiet(
                    icon: Symbols.open_in_browser_rounded,
                    label: l10n.version_history_view_on_github,
                    onPressed: () {
                      Navigator.pop(dialogContext);
                      _openUrl(context, commit.url);
                    },
                  )
                : ShioriButton(
                    icon: Symbols.open_in_browser_rounded,
                    label: l10n.version_history_view_on_github,
                    onPressed: () {
                      Navigator.pop(dialogContext);
                      _openUrl(context, commit.url);
                    },
                  ),
          if (!isCurrent &&
              repo != null &&
              DesktopSourceUpdater.canBuildLocally())
            ShioriButton(
              icon: isAhead
                  ? Symbols.system_update_rounded
                  : Symbols.download_rounded,
              label: isAhead
                  ? l10n.version_history_update
                  : l10n.version_history_install,
              onPressed: () {
                Navigator.pop(dialogContext);
                showUpdateDialog(
                  context,
                  UpdateInfo(
                    version: installedVersion,
                    notes: '',
                    pageUrl: commit.url.isNotEmpty
                        ? commit.url
                        : repo!.branchUrl(),
                    publishedAt: commit.date,
                    commitSha: commit.sha,
                    currentCommitSha: currentCommitSha,
                    repository: repo!.slug,
                    branch: repo!.branch,
                    commits: [commit],
                    compareUrl: commit.url.isNotEmpty
                        ? commit.url
                        : repo!.branchUrl(),
                    isCommitUpdate: true,
                  ),
                  actionLabelOverride: isAhead
                      ? l10n.version_history_update
                      : l10n.version_history_install,
                );
              },
            ),
        ],
      ),
    );
  }
}

Future<void> _openUrl(BuildContext context, String url) async {
  final message = context.l10n.could_not_launch_url(url);
  if (!await ExternalBrowser.open(url)) {
    botToast(message, second: 3);
  }
}
