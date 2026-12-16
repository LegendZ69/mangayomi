import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/app_update/desktop_app_updater.dart';
import 'package:mangayomi/services/app_update/github_update_service.dart';
import 'package:mangayomi/services/app_update/resumable_download.dart';
import 'package:mangayomi/services/fetch_sources_list.dart';
import 'package:mangayomi/utils/app_build_info.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

export 'package:mangayomi/services/app_update/desktop_app_updater.dart'
    show
        DesktopAppUpdater,
        DesktopAssetKind,
        DesktopAssetSelection,
        DesktopInstallOutcome,
        LinuxInstallKind,
        hasPlatformAssets,
        pickApk,
        pickDesktopAsset,
        pickLinuxAsset,
        pickMacOsAsset,
        pickWindowsAsset;
export 'package:mangayomi/services/app_update/desktop_source_updater.dart'
    show
        DesktopSourceUpdater,
        SourceUpdateCancelledException,
        SourceUpdateProgress,
        SourceUpdateStage;
export 'package:mangayomi/services/app_update/github_update_service.dart'
    show
        AppUpdateChannel,
        CommitComparison,
        CommitInfo,
        GitHubApiException,
        GitHubRepoSpec,
        GitHubUpdateService,
        UpdateAsset,
        UpdateInfo,
        UpdateRepoPreset;

part 'check_for_update.g.dart';

/// Snapshot of the running build's version and commit metadata.
class AppBuildSnapshot {
  const AppBuildSnapshot({
    required this.version,
    required this.buildNumber,
    this.commitSha,
    this.branch,
  });

  final String version;
  final String buildNumber;
  final String? commitSha;
  final String? branch;

  String? get shortCommitSha =>
      commitSha == null ? null : AppBuildInfo.shortSha(commitSha!);
}

/// Snapshot of branch commits and how far ahead they are of the current build.
class CommitHistorySnapshot {
  const CommitHistorySnapshot({
    required this.repository,
    required this.commits,
    this.currentCommitSha,
    this.baselineTagSha,
    this.comparison,
    this.latestRelease,
  });

  final GitHubRepoSpec repository;
  final List<CommitInfo> commits;
  final String? currentCommitSha;
  final String? baselineTagSha;
  final CommitComparison? comparison;
  final UpdateInfo? latestRelease;

  String? get effectiveBaselineSha => currentCommitSha ?? baselineTagSha;

  int get aheadCount => comparison?.aheadBy ?? 0;

  bool get hasNewerCommits {
    final comp = comparison;
    if (comp != null) return comp.hasNewerCommits;
    final latest = commits.firstOrNull;
    final base = effectiveBaselineSha;
    if (latest == null || base == null) return false;
    return !latest.sha.startsWith(base) && !base.startsWith(latest.sha);
  }
}

@riverpod
class CheckForAppUpdates extends _$CheckForAppUpdates {
  @override
  bool build() {
    return settingsRepository.currentIfReady?.checkForAppUpdates ?? true;
  }

  void set(bool value) {
    state = value;
    settingsRepository.update((s) => s.checkForAppUpdates = value);
  }
}

@riverpod
class UpdateRepository extends _$UpdateRepository {
  @override
  String build() {
    final stored = settingsRepository.currentIfReady?.updateRepository;
    return GitHubRepoSpec.resolveConfigured(stored).slug;
  }

  Future<void> set(String slug) async {
    final resolved = GitHubRepoSpec.resolve(slug).slug;
    state = resolved;
    await settingsRepository.update((s) => s.updateRepository = resolved);
  }
}

@riverpod
class UpdateBranch extends _$UpdateBranch {
  @override
  String build() {
    final stored = settingsRepository.currentIfReady?.updateBranch?.trim();
    if (stored != null && GitHubRepoSpec.isValidBranch(stored)) {
      return stored;
    }
    return 'main';
  }

  Future<void> set(String branch) async {
    final clean = branch.trim();
    if (!GitHubRepoSpec.isValidBranch(clean)) return;
    state = clean;
    await settingsRepository.update((s) => s.updateBranch = clean);
  }
}

@riverpod
class UpdateChannel extends _$UpdateChannel {
  @override
  AppUpdateChannel build() {
    return AppUpdateChannel.fromIndex(
      settingsRepository.currentIfReady?.updateChannel,
    );
  }

  Future<void> set(AppUpdateChannel channel) async {
    state = channel;
    await settingsRepository.update((s) => s.updateChannel = channel.index);
  }
}

@riverpod
Future<AppBuildSnapshot> currentBuildInfo(Ref ref) async {
  final info = await PackageInfo.fromPlatform();
  final settings = settingsRepository.currentIfReady;
  final commitSha = AppBuildInfo.effectiveInstalledCommit(
    appVersion: info.version,
    settingsCommitSha: settings?.installedCommitSha,
    settingsCommitVersion: settings?.installedCommitVersion,
  );
  final branch = AppBuildInfo.resolveLocalGitBranch();
  return AppBuildSnapshot(
    version: info.version,
    buildNumber: info.buildNumber,
    commitSha: commitSha,
    branch: branch,
  );
}

@riverpod
Future<List<UpdateInfo>> versionReleases(Ref ref) {
  final repoSlug = ref.watch(updateRepositoryProvider);
  final branch = ref.watch(updateBranchProvider);
  final repo = GitHubRepoSpec.resolve(repoSlug, branch: branch);
  return GitHubUpdateService.fetchReleases(repo);
}

@riverpod
Future<CommitHistorySnapshot> versionCommits(Ref ref) async {
  final repoSlug = ref.watch(updateRepositoryProvider);
  final branch = ref.watch(updateBranchProvider);
  final repo = GitHubRepoSpec.resolve(repoSlug, branch: branch);
  return fetchCommitHistorySnapshot(repo: repo);
}

/// Persists [commitSha] as the installed commit for [version] in device-local
/// settings (best-effort; no-op if Isar is unavailable in tests).
Future<void> recordInstalledCommit({
  required String version,
  String? commitSha,
}) async {
  final cleanSha = AppBuildInfo.normalizeSha(commitSha);
  if (cleanSha == null) return;
  try {
    if (settingsRepository.currentIfReady == null) return;
    await settingsRepository.updateLocalState((s) {
      s.installedCommitSha = cleanSha;
      s.installedCommitVersion = version;
      s.dismissedCommitSha = null;
    });
  } catch (_) {
    // Best-effort outside initialized app storage.
  }
}

/// Persists [commitSha] so startup auto-checks skip prompting for it again.
Future<void> dismissCommitPrompt(String? commitSha) async {
  final cleanSha = AppBuildInfo.normalizeSha(commitSha);
  if (cleanSha == null) return;
  try {
    if (settingsRepository.currentIfReady == null) return;
    await settingsRepository.updateLocalState((s) {
      s.dismissedCommitSha = cleanSha;
    });
  } catch (_) {
    // Best-effort outside initialized app storage.
  }
}

GitHubRepoSpec _configuredRepo() {
  final settings = settingsRepository.currentIfReady;
  return GitHubRepoSpec.resolveConfigured(
    settings?.updateRepository,
    branch: settings?.updateBranch,
  );
}

AppUpdateChannel _configuredChannel() {
  final settings = settingsRepository.currentIfReady;
  return AppUpdateChannel.fromIndex(settings?.updateChannel);
}

/// Automatic update-check provider.
///
/// Respects the user's [checkForAppUpdatesProvider] preference. Returns
/// [UpdateInfo] when a newer version (or commit, when the Latest commits
/// channel is selected) exists, `null` otherwise.
@riverpod
Future<UpdateInfo?> checkForUpdate(Ref ref) async {
  if (!ref.read(checkForAppUpdatesProvider)) return null;
  try {
    return await _getUpdateIfAvailable(isStartupAutoCheck: true);
  } catch (_) {
    // The check at startup stays quiet when it fails: nobody asked for it.
    return null;
  }
}

/// Compares the running build against the configured GitHub repository's
/// latest release (and latest commit when [channel] is
/// [AppUpdateChannel.latestCommit]).
Future<UpdateInfo?> _getUpdateIfAvailable({
  http.Client? client,
  GitHubRepoSpec? repo,
  AppUpdateChannel? channel,
  bool isStartupAutoCheck = false,
}) async {
  final info = await PackageInfo.fromPlatform();
  if (kDebugMode) {
    log(info.data.toString());
  }
  final settings = settingsRepository.currentIfReady;
  final targetRepo = repo ?? _configuredRepo();
  final targetChannel = channel ?? _configuredChannel();
  final currentCommit = AppBuildInfo.effectiveInstalledCommit(
    appVersion: info.version,
    settingsCommitSha: settings?.installedCommitSha,
    settingsCommitVersion: settings?.installedCommitVersion,
  );

  final includePreReleases = targetChannel != AppUpdateChannel.releases;
  final List<UpdateInfo> recentReleases;
  final UpdateInfo? latestRelease;
  if (includePreReleases) {
    recentReleases = await GitHubUpdateService.fetchReleases(
      targetRepo,
      perPage: 10,
      client: client,
    );
    latestRelease = _pickLatestVersionedRelease(recentReleases);
  } else {
    final single = await GitHubUpdateService.fetchLatestRelease(
      targetRepo,
      includePreReleases: false,
      client: client,
    );
    recentReleases = single == null ? const [] : [single];
    latestRelease = single;
  }

  final hasNewerRelease =
      latestRelease != null &&
      compareVersions(info.version, latestRelease.version) < 0 &&
      hasPlatformAssets(latestRelease.assets, isTvMode: isTv);

  if (hasNewerRelease) {
    final found = latestRelease.copyWith(
      repository: targetRepo.slug,
      branch: targetRepo.branch,
      currentCommitSha: currentCommit,
    );
    if (client == null) {
      _prefetchDesktopUpdateInBackground(found);
    }
    return found;
  }

  if (targetChannel != AppUpdateChannel.latestCommit) {
    return null;
  }

  final commitUpdate = await _checkLatestCommitUpdate(
    repo: targetRepo,
    currentVersion: info.version,
    currentCommitSha: currentCommit,
    dismissedCommitSha: isStartupAutoCheck
        ? settings?.dismissedCommitSha
        : null,
    isStartupAutoCheck: isStartupAutoCheck,
    latestRelease:
        (latestRelease != null &&
            hasPlatformAssets(latestRelease.assets, isTvMode: isTv))
        ? latestRelease
        : null,
    recentReleases: recentReleases,
    client: client,
  );
  if (commitUpdate != null && client == null) {
    _prefetchDesktopUpdateInBackground(commitUpdate);
  }
  return commitUpdate;
}

final RegExp _semverStartPattern = RegExp(r'^\d+\.\d+');

UpdateInfo? _pickLatestVersionedRelease(List<UpdateInfo> releases) {
  for (final release in releases) {
    if (_semverStartPattern.hasMatch(release.version)) {
      return release;
    }
  }
  return releases.firstOrNull;
}

List<UpdateAsset> _findMatchingPrebuiltAssets(
  String targetCommitSha,
  List<UpdateInfo> releases,
  UpdateInfo? latestRelease,
) {
  final candidates = <UpdateInfo>[...releases, ?latestRelease];
  for (final release in candidates) {
    if (release.commitSha != null &&
        _sameSha(release.commitSha!, targetCommitSha) &&
        hasPlatformAssets(release.assets, isTvMode: isTv)) {
      return release.assets;
    }
  }
  return const <UpdateAsset>[];
}

/// Silently pre-downloads an installable desktop update package in the
/// background so clicking "Update" swaps and restarts almost instantaneously.
void _prefetchDesktopUpdateInBackground(UpdateInfo update) {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return;
  if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return;
  final selection = pickDesktopAsset(update.assets);
  if (selection == null || !selection.replacesAndRestarts) return;
  final uri = Uri.tryParse(selection.asset.url);
  if (uri == null) return;
  final fileName = selection.asset.fileName.isNotEmpty
      ? selection.asset.fileName
      : 'Mangayomi-update';
  getTemporaryDirectory().then((tmpDir) {
    final workDirName = DesktopUpdatePrefetcher.workDirName(
      version: update.version,
      commitSha: update.commitSha,
    );
    final file = File(p.join(tmpDir.path, 'mangayomi_update', workDirName, fileName));
    DesktopUpdatePrefetcher.startBackground(
      url: uri,
      file: file,
      expectedSize: selection.asset.size,
    );
  }).catchError((_) {});
}

Future<UpdateInfo?> _checkLatestCommitUpdate({
  required GitHubRepoSpec repo,
  required String currentVersion,
  required String? currentCommitSha,
  required String? dismissedCommitSha,
  required bool isStartupAutoCheck,
  UpdateInfo? latestRelease,
  List<UpdateInfo> recentReleases = const [],
  http.Client? client,
}) async {
  final latestCommit = await GitHubUpdateService.fetchLatestCommit(
    repo,
    client: client,
  );
  final baseSha =
      currentCommitSha ??
      await GitHubUpdateService.fetchTagCommitSha(
        repo,
        currentVersion,
        client: client,
      );

  if (baseSha != null) {
    if (_sameSha(baseSha, latestCommit.sha)) {
      return null;
    }
    final comparison = await GitHubUpdateService.compareCommits(
      repo,
      base: baseSha,
      head: latestCommit.sha,
      client: client,
    );
    if (!comparison.hasNewerCommits) {
      return null;
    }
    if (isStartupAutoCheck &&
        dismissedCommitSha != null &&
        _sameSha(dismissedCommitSha, latestCommit.sha)) {
      return null;
    }
    final workflowRunUrl = await GitHubUpdateService.fetchLatestWorkflowRunUrl(
      repo,
      headSha: latestCommit.sha,
      client: client,
    );
    final matchingAssets = _findMatchingPrebuiltAssets(
      latestCommit.sha,
      recentReleases,
      latestRelease,
    );
    return UpdateInfo(
      version: currentVersion,
      notes: '',
      pageUrl: comparison.compareUrl,
      assets: matchingAssets,
      publishedAt: latestCommit.date,
      commitSha: latestCommit.sha,
      currentCommitSha: baseSha,
      repository: repo.slug,
      branch: repo.branch,
      commitsAhead: comparison.aheadBy,
      commits: comparison.commits,
      compareUrl: comparison.compareUrl,
      workflowRunUrl: workflowRunUrl,
      isCommitUpdate: true,
      latestRelease: latestRelease,
    );
  }

  // Without any local commit SHA or matching release tag, avoid nagging on
  // startup, but still surface recent commits on an explicit manual check.
  if (isStartupAutoCheck) return null;
  if (dismissedCommitSha != null &&
      _sameSha(dismissedCommitSha, latestCommit.sha)) {
    return null;
  }
  final recentCommits = await GitHubUpdateService.fetchCommits(
    repo,
    perPage: 15,
    client: client,
  );
  final workflowRunUrl = await GitHubUpdateService.fetchLatestWorkflowRunUrl(
    repo,
    headSha: latestCommit.sha,
    client: client,
  );
  final matchingAssets = _findMatchingPrebuiltAssets(
    latestCommit.sha,
    recentReleases,
    latestRelease,
  );
  return UpdateInfo(
    version: currentVersion,
    notes: '',
    pageUrl: repo.branchUrl(),
    assets: matchingAssets,
    publishedAt: latestCommit.date,
    commitSha: latestCommit.sha,
    currentCommitSha: null,
    repository: repo.slug,
    branch: repo.branch,
    commitsAhead: recentCommits.length,
    commits: recentCommits,
    compareUrl: repo.branchUrl(),
    workflowRunUrl: workflowRunUrl,
    isCommitUpdate: true,
    latestRelease: latestRelease,
  );
}

bool _sameSha(String a, String b) {
  final left = a.toLowerCase();
  final right = b.toLowerCase();
  return left == right || left.startsWith(right) || right.startsWith(left);
}

/// Fetches recent commits on [repo] and compares them against the running
/// build commit (or matching release tag fallback).
Future<CommitHistorySnapshot> fetchCommitHistorySnapshot({
  GitHubRepoSpec? repo,
  http.Client? client,
}) async {
  final targetRepo = repo ?? _configuredRepo();
  final info = await PackageInfo.fromPlatform();
  final settings = settingsRepository.currentIfReady;
  final currentCommit = AppBuildInfo.effectiveInstalledCommit(
    appVersion: info.version,
    settingsCommitSha: settings?.installedCommitSha,
    settingsCommitVersion: settings?.installedCommitVersion,
  );

  final commits = await GitHubUpdateService.fetchCommits(
    targetRepo,
    perPage: 30,
    client: client,
  );

  String? baselineTagSha;
  var effectiveBase = currentCommit;
  if (effectiveBase == null) {
    try {
      baselineTagSha = await GitHubUpdateService.fetchTagCommitSha(
        targetRepo,
        info.version,
        client: client,
      );
      effectiveBase = baselineTagSha;
    } catch (_) {
      // Optional baseline lookup; keep the fetched commit history even if
      // GitHub rate-limits or rejects the secondary tag request.
    }
  }

  CommitComparison? comparison;
  final headSha = commits.firstOrNull?.sha;
  if (effectiveBase != null &&
      headSha != null &&
      !_sameSha(effectiveBase, headSha)) {
    final baseIndex = commits.indexWhere(
      (c) => _sameSha(c.sha, effectiveBase!),
    );
    if (baseIndex > 0) {
      comparison = CommitComparison(
        baseSha: commits[baseIndex].sha,
        headSha: headSha,
        aheadBy: baseIndex,
        status: 'ahead',
        compareUrl:
            '${targetRepo.htmlUrl}/compare/${AppBuildInfo.shortSha(commits[baseIndex].sha)}...${AppBuildInfo.shortSha(headSha)}',
        commits: commits.sublist(0, baseIndex),
      );
    } else if (baseIndex < 0) {
      try {
        comparison = await GitHubUpdateService.compareCommits(
          targetRepo,
          base: effectiveBase,
          head: headSha,
          client: client,
        );
      } catch (_) {
        // Optional comparison enrichment; preserve the commit list we fetched.
      }
    }
  }

  return CommitHistorySnapshot(
    repository: targetRepo,
    commits: commits,
    currentCommitSha: currentCommit,
    baselineTagSha: baselineTagSha,
    comparison: comparison,
  );
}

/// Performs an update check unconditionally, ignoring the auto-update setting.
///
/// Throws when it could not check, which the reader is told: answering null
/// then said "No new updates" while offline or over GitHub's rate limit.
Future<UpdateInfo?> performManualUpdateCheck({
  @visibleForTesting http.Client? client,
  GitHubRepoSpec? repo,
  AppUpdateChannel? channel,
}) => _getUpdateIfAvailable(
  client: client,
  repo: repo,
  channel: channel,
  isStartupAutoCheck: false,
);

/// Checks explicitly for newer commits on the configured repository & branch,
/// regardless of whether the auto-update channel is set to Releases.
Future<UpdateInfo?> performManualCommitCheck({
  @visibleForTesting http.Client? client,
  GitHubRepoSpec? repo,
}) async {
  final info = await PackageInfo.fromPlatform();
  final settings = settingsRepository.currentIfReady;
  final targetRepo = repo ?? _configuredRepo();
  final currentCommit = AppBuildInfo.effectiveInstalledCommit(
    appVersion: info.version,
    settingsCommitSha: settings?.installedCommitSha,
    settingsCommitVersion: settings?.installedCommitVersion,
  );
  final recentReleases = await GitHubUpdateService.fetchReleases(
    targetRepo,
    perPage: 10,
    client: client,
  );
  final latestRelease = _pickLatestVersionedRelease(recentReleases);
  final installableRelease =
      (latestRelease != null &&
          compareVersions(info.version, latestRelease.version) < 0 &&
          hasPlatformAssets(latestRelease.assets, isTvMode: isTv))
      ? latestRelease.copyWith(
          repository: targetRepo.slug,
          branch: targetRepo.branch,
          currentCommitSha: currentCommit,
        )
      : null;

  final commitUpdate = await _checkLatestCommitUpdate(
    repo: targetRepo,
    currentVersion: info.version,
    currentCommitSha: currentCommit,
    dismissedCommitSha: null,
    isStartupAutoCheck: false,
    latestRelease: installableRelease,
    recentReleases: recentReleases,
    client: client,
  );
  if (commitUpdate != null && client == null) {
    _prefetchDesktopUpdateInBackground(commitUpdate);
  }
  return commitUpdate;
}
