import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' show DateFormat;
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

const String _customOptionSentinel = '__custom__';

/// Formats a GitHub update/version-history failure into a clear user-facing
/// message (missing repository/branch, rate limit with reset time, or offline).
String describeGitHubUpdateError(
  AppLocalizations l10n,
  Object error, {
  required GitHubRepoSpec repo,
  required String fallback,
  String? localeTag,
  bool repoOnlyEndpoint = false,
}) {
  if (error is GitHubApiException) {
    if (error.isRateLimited) {
      final reset = error.rateLimitResetAt;
      if (reset != null) {
        final formatted = DateFormat.Hm(localeTag).format(reset);
        return l10n.update_error_rate_limited_until(formatted);
      }
      return l10n.update_error_rate_limited;
    }
    if (error.isBranchOrCommitNotFound) {
      return l10n.update_error_branch_not_found(repo.slug, repo.branch);
    }
    if (error.statusCode == 404) {
      if (repoOnlyEndpoint ||
          (error.uri?.path.endsWith('/releases') ?? false)) {
        return l10n.update_error_repo_not_found(repo.slug);
      }
      return l10n.update_error_repo_or_branch_not_found(repo.slug, repo.branch);
    }
  }
  if (error is SocketException ||
      error is http.ClientException ||
      error is TimeoutException) {
    return l10n.update_error_network;
  }
  return fallback;
}

/// Builds the Shiori choice items for selecting the GitHub repository.
List<ShioriChoice<String>> buildUpdateRepoChoices(
  AppLocalizations l10n,
  String currentSlug,
) {
  final presets = UpdateRepoPreset.effectivePresets();
  final isPreset = presets.any(
    (p) => p.slug.toLowerCase() == currentSlug.toLowerCase(),
  );
  return [
    for (final preset in presets)
      ShioriChoice(
        preset.slug,
        preset.slug,
        icon: preset.isOfficial
            ? Symbols.verified_rounded
            : Symbols.fork_right_rounded,
      ),
    if (!isPreset)
      ShioriChoice(
        currentSlug,
        currentSlug,
        icon: Symbols.folder_shared_rounded,
      ),
    ShioriChoice(
      _customOptionSentinel,
      l10n.update_repository_custom,
      icon: Symbols.edit_rounded,
    ),
  ];
}

/// Builds the Shiori choice items for selecting the tracked branch.
List<ShioriChoice<String>> buildUpdateBranchChoices(
  AppLocalizations l10n,
  String currentBranch,
) {
  const presets = ['main', 'better-mangayomi'];
  return [
    for (final branch in presets)
      ShioriChoice(branch, branch, icon: Symbols.commit_rounded),
    if (!presets.contains(currentBranch))
      ShioriChoice(currentBranch, currentBranch, icon: Symbols.commit_rounded),
    ShioriChoice(
      _customOptionSentinel,
      l10n.update_branch_custom,
      icon: Symbols.edit_rounded,
    ),
  ];
}

/// Applies a picked repository option (opening a prompt when custom is chosen)
/// and invalidates cached history providers when changed.
Future<bool> applyUpdateRepoSelection(
  BuildContext context,
  WidgetRef ref, {
  required String currentSlug,
  required String selected,
}) async {
  String next = selected;
  if (selected == _customOptionSentinel) {
    final l10n = context.l10n;
    final entered = await showShioriPrompt(
      context,
      title: l10n.update_repository_custom,
      confirmLabel: MaterialLocalizations.of(context).okButtonLabel,
      initialValue: currentSlug,
      hint: l10n.update_repository_custom_hint,
      validator: (text) => GitHubRepoSpec.tryParse(text) == null
          ? l10n.update_repository_invalid
          : null,
    );
    if (entered == null) return false;
    final parsed = GitHubRepoSpec.tryParse(entered);
    if (parsed == null) return false;
    next = parsed.slug;
  }
  if (next == currentSlug) return false;
  await ref.read(updateRepositoryProvider.notifier).set(next);
  ref.invalidate(versionReleasesProvider);
  ref.invalidate(versionCommitsProvider);
  return true;
}

/// Applies a picked branch option (opening a prompt when custom is chosen)
/// and invalidates commit history when changed.
Future<bool> applyUpdateBranchSelection(
  BuildContext context,
  WidgetRef ref, {
  required String currentBranch,
  required String selected,
}) async {
  String next = selected;
  if (selected == _customOptionSentinel) {
    final l10n = context.l10n;
    final entered = await showShioriPrompt(
      context,
      title: l10n.update_branch_custom,
      confirmLabel: MaterialLocalizations.of(context).okButtonLabel,
      initialValue: currentBranch,
      hint: l10n.update_branch_custom_hint,
      validator: (text) =>
          GitHubRepoSpec.isValidBranch(text) ? null : l10n.update_branch_invalid,
    );
    if (entered == null) return false;
    next = entered.trim();
  }
  if (next == currentBranch) return false;
  await ref.read(updateBranchProvider.notifier).set(next);
  ref.invalidate(versionCommitsProvider);
  return true;
}

/// Opens the repository sheet directly (for use from Version History header).
Future<void> showUpdateRepoSheet(
  BuildContext context,
  WidgetRef ref,
  String currentSlug,
) async {
  final l10n = context.l10n;
  final picked = await showShioriChoice<String>(
    context,
    title: l10n.update_repository,
    options: buildUpdateRepoChoices(l10n, currentSlug),
    selected: currentSlug,
  );
  if (picked == null || !context.mounted) return;
  await applyUpdateRepoSelection(
    context,
    ref,
    currentSlug: currentSlug,
    selected: picked,
  );
}

/// Opens the branch sheet directly (for use from Version History header).
Future<void> showUpdateBranchSheet(
  BuildContext context,
  WidgetRef ref,
  String currentBranch,
) async {
  final l10n = context.l10n;
  final picked = await showShioriChoice<String>(
    context,
    title: l10n.update_branch,
    options: buildUpdateBranchChoices(l10n, currentBranch),
    selected: currentBranch,
  );
  if (picked == null || !context.mounted) return;
  await applyUpdateBranchSelection(
    context,
    ref,
    currentBranch: currentBranch,
    selected: picked,
  );
}
