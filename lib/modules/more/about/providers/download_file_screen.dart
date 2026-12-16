import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' show DateFormat;
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/modules/more/about/providers/release_notes.dart';
import 'package:mangayomi/modules/more/about/widgets/release_notes_view.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/app_update/resumable_download.dart';
import 'package:mangayomi/services/external_browser.dart';
import 'package:mangayomi/utils/app_build_info.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shiori/shiori.dart';

export 'package:mangayomi/services/app_update/resumable_download.dart'
    show ApkDownload, ResumableFileDownload;

/// Offers [update]. A tap beside the dialog does not close it: that would
/// stop a download running in it.
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateInfo update, {
  String? actionLabelOverride,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DownloadFileScreen(
      updateAvailable: update,
      actionLabelOverride: actionLabelOverride,
    ),
  );
}

class DownloadFileScreen extends ConsumerStatefulWidget {
  final UpdateInfo updateAvailable;

  /// Optional override for the primary download button (e.g. "Reinstall" from
  /// Version History).
  final String? actionLabelOverride;

  /// The version running, and the ABIs of an Android device, read from the
  /// platform unless given.
  @visibleForTesting
  final String? currentVersion;
  @visibleForTesting
  final List<String>? androidAbis;

  /// What the package is fetched with, and the folder it goes into, chosen
  /// here unless given.
  @visibleForTesting
  final http.Client? client;
  @visibleForTesting
  final Directory? downloadDirectory;
  @visibleForTesting
  final DesktopAppUpdater? desktopUpdater;
  @visibleForTesting
  final DesktopAssetSelection? desktopAsset;
  @visibleForTesting
  final DesktopSourceUpdater? sourceUpdater;

  const DownloadFileScreen({
    required this.updateAvailable,
    this.actionLabelOverride,
    this.currentVersion,
    this.androidAbis,
    this.client,
    this.downloadDirectory,
    this.desktopUpdater,
    this.desktopAsset,
    this.sourceUpdater,
    super.key,
  });

  @override
  ConsumerState<DownloadFileScreen> createState() => _DownloadFileScreenState();
}

class _DownloadFileScreenState extends ConsumerState<DownloadFileScreen> {
  int _total = 0;
  int _received = 0;
  bool _isDownloading = false;
  bool _isInstalling = false;
  SourceUpdateStage? _sourceStage;
  String? _errorMessage;
  String _currentVersion = '';
  UpdateAsset? _apk;
  DesktopAssetSelection? _desktopSelection;
  bool _canSourceBuildLocally = false;

  /// The last tenth of a percent drawn: see [_onProgress].
  int _progressStep = -1;

  late final http.Client _client = widget.client ?? http.Client();
  ResumableFileDownload? _download;
  PrefetchAttachment? _prefetchAttachment;
  bool _prefetchCancelledByUser = false;
  DesktopSourceUpdater? _activeSourceUpdater;
  final ScrollController _changelogScrollController = ScrollController();

  bool get _isAndroidTarget => Platform.isAndroid || widget.androidAbis != null;

  bool get _isCommitUpdate => widget.updateAvailable.isCommitUpdate;

  bool get _hasDirectReleaseAsset =>
      _isAndroidTarget ? _apk != null : _desktopSelection != null;

  bool get _canSourceBuildCommit =>
      _isCommitUpdate &&
      !_hasDirectReleaseAsset &&
      widget.updateAvailable.commitSha != null &&
      _canSourceBuildLocally;

  /// Whether the update is downloaded/built and installed from here; otherwise
  /// the release/compare page opens in the browser.
  bool get _installsHere {
    if (_isCommitUpdate) {
      return _hasDirectReleaseAsset || _canSourceBuildCommit;
    }
    return _hasDirectReleaseAsset;
  }

  /// Parsed once: the dialog redraws as the download goes.
  late final List<ReleaseNotesSection> _sections = parseReleaseNotes(
    widget.updateAvailable.notes,
  );

  @override
  void initState() {
    super.initState();
    _currentVersion = widget.currentVersion ?? '';
    if (widget.currentVersion == null) _loadCurrentVersion();
    _canSourceBuildLocally =
        widget.sourceUpdater != null ||
        (!_isAndroidTarget && DesktopSourceUpdater.canBuildLocally());
    if (_isAndroidTarget) {
      _apk = pickApk(
        widget.updateAvailable.assets,
        widget.androidAbis ?? const [],
        tv: isTv,
      );
      if (Platform.isAndroid && widget.androidAbis == null) _loadApk();
    } else {
      _desktopSelection =
          widget.desktopAsset ??
          pickDesktopAsset(widget.updateAvailable.assets);
    }
  }

  Future<void> _loadCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _currentVersion = info.version;
        });
      }
    } catch (error, stackTrace) {
      recordError(error, stack: stackTrace, source: 'download_file_screen');
    }
  }

  /// The APK depends on the device, and so does the size on the button.
  Future<void> _loadApk() async {
    try {
      final apk = await _apkForDevice();
      if (mounted) setState(() => _apk = apk);
    } catch (error, stackTrace) {
      recordError(error, stack: stackTrace, source: 'download_file_screen');
    }
  }

  Future<UpdateAsset?> _apkForDevice() async {
    final abis =
        widget.androidAbis ??
        (await DeviceInfoPlugin().androidInfo).supportedAbis;
    return pickApk(widget.updateAvailable.assets, abis, tv: isTv);
  }

  @override
  void dispose() {
    _download?.cancel();
    _prefetchAttachment?.detach();
    _activeSourceUpdater?.cancel();
    if (widget.client == null) _client.close();
    _changelogScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    final update = widget.updateAvailable;
    final body = _isCommitUpdate ? _commitList(context) : _notes(context);
    Widget content(Widget bodyWidget) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: ShioriSpace.s12,
      children: [
        if (_isCommitUpdate)
          _commitHeader(context, update)
        else
          _versions(context, update),
        bodyWidget,
        if (_isCommitUpdate && update.latestRelease != null)
          _installLatestReleaseBanner(context, update.latestRelease!),
        if (_isDownloading)
          _progress(context)
        else if (_errorMessage != null)
          _error(context)
        else
          _whatHappensNext(context),
      ],
    );
    // On a phone on its side, nothing would be left for the notes: the whole
    // content scrolls instead.
    final short = MediaQuery.sizeOf(context).height < 480;
    return PopScope(
      canPop: !_isDownloading,
      child: ShioriDialog(
        title: _isCommitUpdate
            ? l10n.update_commit_dialog_title
            : l10n.new_update_available,
        content: SizedBox(
          width: 440,
          child: short
              ? SingleChildScrollView(child: content(body))
              : content(Flexible(child: body)),
        ),
        actions: [
          if (_isCommitUpdate && update.commitSha != null && !_isDownloading)
            ShioriButton.quiet(
              label: l10n.update_dismiss_commit,
              onPressed: () async {
                await dismissCommitPrompt(update.commitSha);
                if (context.mounted) Navigator.pop(context);
              },
            ),
          ShioriButton.quiet(
            label: _isDownloading ? l10n.cancel : l10n.update_later,
            onPressed: () async {
              if (_isDownloading) {
                try {
                  await _download?.cancel();
                  if (_prefetchAttachment != null) {
                    _prefetchCancelledByUser = true;
                    await _prefetchAttachment?.cancel();
                  }
                  await _activeSourceUpdater?.cancel();
                } catch (error, stackTrace) {
                  recordError(
                    error,
                    stack: stackTrace,
                    source: 'download_file_screen',
                  );
                }
              }
              if (context.mounted) {
                Navigator.pop(context);
              }
            },
          ),
          if (!_isDownloading)
            ShioriButton(
              icon: _errorMessage != null
                  ? Symbols.refresh_rounded
                  : _isCommitUpdate && _installsHere
                  ? Symbols.system_update_rounded
                  : _installsHere
                  ? Symbols.download_rounded
                  : Symbols.open_in_browser_rounded,
              label: _actionLabel(context),
              onPressed: _handleDownloadOrOpen,
            ),
        ],
      ),
    );
  }

  String _actionLabel(BuildContext context) {
    final l10n = context.l10n;
    if (_errorMessage != null) return l10n.retry;
    if (_isCommitUpdate) {
      if (_installsHere) {
        return widget.actionLabelOverride ?? l10n.version_history_update;
      }
      return l10n.update_view_changes;
    }
    if (_installsHere) {
      return widget.actionLabelOverride ?? l10n.download;
    }
    return l10n.open_in_browser;
  }

  String _megabytes(int bytes) => '${(bytes / 1048576).round()} MB';

  Widget _versions(BuildContext context, UpdateInfo update) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final published = update.publishedAt;
    final size = _installsHere
        ? (_isAndroidTarget
              ? (_apk?.size ?? 0)
              : (_desktopSelection?.asset.size ?? 0))
        : 0;
    final details = [
      if (published != null)
        l10n.update_published(
          DateFormat.yMMMd(
            currentLocale(context).toLanguageTag(),
          ).format(published),
        ),
      if (size > 0) _megabytes(size),
    ].join(' · ');
    final arrow = Directionality.of(context) == TextDirection.rtl
        ? Symbols.arrow_back_rounded
        : Symbols.arrow_forward_rounded;
    return Container(
      padding: const EdgeInsets.all(ShioriSpace.s12),
      decoration: BoxDecoration(
        color: tokens.color.ink2,
        borderRadius: BorderRadius.circular(ShioriShape.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: ShioriSpace.s8,
        children: [
          Row(
            spacing: ShioriSpace.s12,
            children: [
              if (_currentVersion.isNotEmpty) ...[
                Expanded(
                  child: _version(
                    context,
                    label: l10n.update_installed_version,
                    value: 'v$_currentVersion',
                    color: tokens.color.fgMuted,
                  ),
                ),
                Icon(arrow, size: 20, color: tokens.color.fgMuted),
              ],
              Expanded(
                child: _version(
                  context,
                  label: l10n.update_new_version,
                  value: 'v${update.version}',
                  color: tokens.color.accentInk,
                ),
              ),
            ],
          ),
          if (details.isNotEmpty || update.isPreRelease)
            Row(
              spacing: ShioriSpace.s8,
              children: [
                if (details.isNotEmpty)
                  Expanded(child: Text(details, style: tokens.caption))
                else
                  const Spacer(),
                if (update.isPreRelease)
                  ShioriStatusChip(
                    kind: ShioriStatusKind.newChapter,
                    label: l10n.update_pre_release,
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _commitHeader(BuildContext context, UpdateInfo update) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final arrow = Directionality.of(context) == TextDirection.rtl
        ? Symbols.arrow_back_rounded
        : Symbols.arrow_forward_rounded;
    final currentLabel = update.currentCommitSha != null
        ? AppBuildInfo.shortSha(update.currentCommitSha!)
        : (_currentVersion.isNotEmpty
              ? 'v$_currentVersion'
              : l10n.update_commit_unknown);
    final latestLabel = update.commitSha != null
        ? AppBuildInfo.shortSha(update.commitSha!)
        : l10n.update_latest_commit;
    final repoInfo = [
      if (update.repository != null) update.repository!,
      if (update.branch != null) update.branch!,
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(ShioriSpace.s12),
      decoration: BoxDecoration(
        color: tokens.color.ink2,
        borderRadius: BorderRadius.circular(ShioriShape.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: ShioriSpace.s8,
        children: [
          Row(
            spacing: ShioriSpace.s12,
            children: [
              Expanded(
                child: _version(
                  context,
                  label: l10n.update_current_commit,
                  value: currentLabel,
                  color: tokens.color.fgMuted,
                ),
              ),
              Icon(arrow, size: 20, color: tokens.color.fgMuted),
              Expanded(
                child: _version(
                  context,
                  label: l10n.update_latest_commit,
                  value: latestLabel,
                  color: tokens.color.accentInk,
                ),
              ),
            ],
          ),
          Row(
            spacing: ShioriSpace.s8,
            children: [
              Expanded(
                child: Text(
                  repoInfo.isNotEmpty ? repoInfo : '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.caption,
                ),
              ),
              if ((update.commitsAhead ?? 0) > 0)
                ShioriStatusChip(
                  kind: ShioriStatusKind.newChapter,
                  label: l10n.update_commits_ahead(update.commitsAhead!),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _version(
    BuildContext context, {
    required String label,
    required String value,
    required Color color,
  }) {
    final tokens = context.shiori;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: ShioriSpace.s4,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tokens.caption,
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            value,
            maxLines: 1,
            style: tokens.text.section.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _notes(BuildContext context) {
    final tokens = context.shiori;
    final screenHeight = MediaQuery.sizeOf(context).height;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(96, math.min(260, screenHeight * 0.32)),
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: tokens.color.hairline),
          borderRadius: BorderRadius.circular(ShioriShape.card),
        ),
        child: Scrollbar(
          controller: _changelogScrollController,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _changelogScrollController,
            padding: const EdgeInsets.all(ShioriSpace.s12),
            child: ReleaseNotesView(sections: _sections),
          ),
        ),
      ),
    );
  }

  Widget _commitList(BuildContext context) {
    final tokens = context.shiori;
    final commits = widget.updateAvailable.commits;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final localeTag = currentLocale(context).toLanguageTag();

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(96, math.min(260, screenHeight * 0.32)),
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: tokens.color.hairline),
          borderRadius: BorderRadius.circular(ShioriShape.card),
        ),
        child: Scrollbar(
          controller: _changelogScrollController,
          thumbVisibility: true,
          child: ListView.separated(
            controller: _changelogScrollController,
            shrinkWrap: true,
            padding: const EdgeInsets.all(ShioriSpace.s12),
            itemCount: commits.length,
            separatorBuilder: (_, _) => const Divider(height: ShioriSpace.s16),
            itemBuilder: (context, index) {
              final commit = commits[index];
              final dateText = commit.date != null
                  ? DateFormat.yMMMd(localeTag).format(commit.date!)
                  : null;
              final meta = [
                commit.shortSha,
                commit.authorName,
                ?dateText,
              ].join(' · ');
              return InkWell(
                borderRadius: BorderRadius.circular(ShioriShape.badge),
                onTap: commit.url.isEmpty
                    ? null
                    : () => _launchInBrowser(Uri.parse(commit.url)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: ShioriSpace.s4,
                  children: [
                    Text(
                      commit.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.text.row.copyWith(color: tokens.color.fg),
                    ),
                    Text(meta, style: tokens.caption),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _installLatestReleaseBanner(
    BuildContext context,
    UpdateInfo latestRelease,
  ) {
    final l10n = context.l10n;
    return Row(
      spacing: ShioriSpace.s8,
      children: [
        Expanded(
          child: ShioriButton.secondary(
            icon: Symbols.system_update_rounded,
            label: l10n.update_commit_install_release(latestRelease.version),
            onPressed: () {
              Navigator.pop(context);
              showUpdateDialog(context, latestRelease);
            },
          ),
        ),
        if (widget.updateAvailable.workflowRunUrl != null)
          ShioriButton.quiet(
            icon: Symbols.build_circle_rounded,
            label: l10n.update_view_ci_build,
            onPressed: () => _launchInBrowser(
              Uri.parse(widget.updateAvailable.workflowRunUrl!),
            ),
          ),
      ],
    );
  }

  Widget _whatHappensNext(BuildContext context) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final String hintText;
    if (_canSourceBuildCommit) {
      hintText = l10n.update_commit_hint_in_app;
    } else if (_isCommitUpdate && !_installsHere) {
      hintText = l10n.update_commit_hint;
    } else if (!_installsHere) {
      hintText = l10n.update_hint_browser;
    } else if (_isAndroidTarget) {
      hintText = l10n.update_hint_install;
    } else if (_desktopSelection?.replacesAndRestarts ?? false) {
      hintText = l10n.update_hint_install_desktop;
    } else {
      hintText = l10n.update_hint_install_desktop_package;
    }

    final compareUrl =
        widget.updateAvailable.compareUrl ?? widget.updateAvailable.pageUrl;
    final showViewChangesLink =
        _isCommitUpdate && _installsHere && compareUrl.isNotEmpty;
    final showCiLink =
        _isCommitUpdate &&
        widget.updateAvailable.latestRelease == null &&
        widget.updateAvailable.workflowRunUrl != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: ShioriSpace.s8,
      children: [
        if (showViewChangesLink || showCiLink)
          Wrap(
            spacing: ShioriSpace.s8,
            runSpacing: ShioriSpace.s4,
            children: [
              if (showViewChangesLink)
                ShioriButton.quiet(
                  icon: Symbols.open_in_browser_rounded,
                  label: l10n.update_view_changes,
                  onPressed: () => _launchInBrowser(Uri.parse(compareUrl)),
                ),
              if (showCiLink)
                ShioriButton.quiet(
                  icon: Symbols.build_circle_rounded,
                  label: l10n.update_view_ci_build,
                  onPressed: () => _launchInBrowser(
                    Uri.parse(widget.updateAvailable.workflowRunUrl!),
                  ),
                ),
            ],
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: ShioriSpace.s8,
          children: [
            Icon(Symbols.info_rounded, size: 16, color: tokens.color.fgMuted),
            Expanded(child: Text(hintText, style: tokens.caption)),
          ],
        ),
      ],
    );
  }

  Widget _progress(BuildContext context) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : 0.0;
    final installingLabel =
        (!_isAndroidTarget &&
            (_canSourceBuildCommit ||
                (_desktopSelection?.replacesAndRestarts ?? false)))
        ? l10n.update_installing_desktop
        : l10n.update_installing;
    final stageLabel = switch (_sourceStage) {
      SourceUpdateStage.downloadingSource => l10n.update_source_downloading,
      SourceUpdateStage.extractingSource => l10n.update_source_extracting,
      SourceUpdateStage.fetchingDependencies =>
        l10n.update_source_fetching_deps,
      SourceUpdateStage.buildingApp => l10n.update_source_building,
      SourceUpdateStage.installing => l10n.update_installing_desktop,
      null => _isInstalling ? installingLabel : l10n.update_downloading,
    };
    final isDeterminateDownload =
        !_isInstalling &&
        (_sourceStage == null ||
            _sourceStage == SourceUpdateStage.downloadingSource) &&
        _total > 0;
    final showDownloadedBytesOnly =
        !_isInstalling &&
        _sourceStage == SourceUpdateStage.downloadingSource &&
        _total == 0 &&
        _received > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: ShioriSpace.s8,
      children: [
        DefaultTextStyle.merge(
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
          child: Row(
            spacing: ShioriSpace.s8,
            children: [
              Expanded(
                child: Text(
                  stageLabel,
                  style: tokens.text.meta.copyWith(
                    color: tokens.color.fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (isDeterminateDownload)
                Text(
                  '${(progress * 100).toStringAsFixed(0)}%  ·  ${(_received / 1048576.0).toStringAsFixed(1)} / ${(_total / 1048576.0).toStringAsFixed(1)} MB',
                  style: tokens.caption,
                )
              else if (showDownloadedBytesOnly)
                Text(
                  '${(_received / 1048576.0).toStringAsFixed(1)} MB',
                  style: tokens.caption,
                ),
            ],
          ),
        ),
        ShioriProgressBar(
          value: isDeterminateDownload ? progress : null,
        ),
      ],
    );
  }

  Widget _error(BuildContext context) {
    final tokens = context.shiori;
    final tone = tokens.color.error.foreground;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 160),
      child: SingleChildScrollView(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: ShioriSpace.s8,
          children: [
            Icon(Symbols.error_rounded, fill: 1, color: tone, size: 20),
            Expanded(
              child: SelectableText(
                _errorMessage ?? '',
                style: tokens.text.meta.copyWith(color: tone),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _isDownloading = false;
      _isInstalling = false;
      _sourceStage = null;
      _errorMessage = message;
    });
  }

  Future<void> _handleDownloadOrOpen() async {
    final l10n = context.l10n;
    if (!_installsHere) {
      final targetUrl = _isCommitUpdate
          ? (widget.updateAvailable.compareUrl ??
                widget.updateAvailable.pageUrl)
          : widget.updateAvailable.pageUrl;
      try {
        await _launchInBrowser(Uri.parse(targetUrl));
        if (mounted) {
          Navigator.pop(context);
        }
      } catch (e, stackTrace) {
        recordError(e, stack: stackTrace, source: 'download_file_screen');
        _fail(l10n.update_browser_failed);
      }
      return;
    }

    setState(() {
      _isDownloading = true;
      _isInstalling = false;
      _sourceStage = null;
      _received = 0;
      _total = 0;
      _errorMessage = null;
    });
    try {
      if (_canSourceBuildCommit) {
        await _downloadAndBuildCommitInApp();
      } else if (_isAndroidTarget) {
        final apk = await _apkForDevice();
        if (apk == null) {
          throw StateError('No APK in ${widget.updateAvailable.pageUrl}');
        }
        await _downloadAndInstallApk(apk);
      } else {
        final selection = _desktopSelection;
        if (selection == null) {
          throw StateError(
            'No desktop update asset in ${widget.updateAvailable.pageUrl}',
          );
        }
        await _downloadAndInstallDesktop(selection);
      }
    } on SourceUpdateCancelledException {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _isInstalling = false;
          _sourceStage = null;
        });
      }
    } catch (e, stackTrace) {
      recordError(e, stack: stackTrace, source: 'download_file_screen');
      _fail(
        _canSourceBuildCommit
            ? l10n.update_source_failed('$e')
            : l10n.update_download_failed('$e'),
      );
    }
  }

  Future<void> _downloadAndBuildCommitInApp() async {
    final l10n = context.l10n;
    final update = widget.updateAvailable;
    final commitSha = update.commitSha;
    if (commitSha == null || commitSha.isEmpty) {
      throw StateError('Missing target commit SHA');
    }
    final repo = GitHubRepoSpec.resolve(
      update.repository,
      branch: update.branch,
    );
    final baseDir =
        widget.downloadDirectory ??
        Directory(
          p.join((await getTemporaryDirectory()).path, 'mangayomi_update'),
        );
    final workDir = await Directory(
      p.join(baseDir.path, 'commit_${AppBuildInfo.shortSha(commitSha)}'),
    ).create(recursive: true);

    final updater =
        widget.sourceUpdater ??
        DesktopSourceUpdater(
          client: widget.client,
          desktopUpdater: widget.desktopUpdater,
        );
    _activeSourceUpdater = updater;
    try {
      final outcome = await updater.updateToCommit(
        repo: repo,
        commitSha: commitSha,
        workDir: workDir,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() {
            _sourceStage = progress.stage;
            _received = progress.receivedBytes;
            _total = progress.totalBytes;
            _isInstalling = progress.stage == SourceUpdateStage.installing;
          });
        },
        onBeforeExit: (builtVersion) => recordInstalledCommit(
          version: builtVersion ?? update.version,
          commitSha: commitSha,
        ),
      );
      if (!mounted) return;
      if (outcome == DesktopInstallOutcome.openedExternalInstaller) {
        botToast(l10n.update_desktop_opened_installer, second: 3);
      }
      if (outcome != DesktopInstallOutcome.restartingForUpdate) {
        await recordInstalledCommit(
          version: update.version,
          commitSha: commitSha,
        );
      }
      if (mounted) {
        Navigator.pop(context);
      }
    } finally {
      if (identical(_activeSourceUpdater, updater)) {
        _activeSourceUpdater = null;
      }
    }
  }

  Future<void> _downloadAndInstallApk(UpdateAsset apk) async {
    final l10n = context.l10n;
    var status = await Permission.storage.status;
    if (!status.isGranted) {
      await Permission.storage.request();
    }
    Directory? dir =
        widget.downloadDirectory ?? Directory('/storage/emulated/0/Download');
    if (!await dir.exists()) dir = await getExternalStorageDirectory();
    final fileName = apk.fileName.isNotEmpty ? apk.fileName : 'Mangayomi.apk';
    final file = File(p.join(dir!.path, fileName));

    final ok = await _fetchAssetWithResume(
      url: apk.url,
      file: file,
      expectedSize: apk.size,
      writeFailedMessage: l10n.update_write_failed,
    );
    if (!ok) return;

    if (mounted) {
      setState(() => _isInstalling = true);
    }
    await _installApk(file, l10n);
  }

  Future<void> _downloadAndInstallDesktop(
    DesktopAssetSelection selection,
  ) async {
    final l10n = context.l10n;
    final baseDir =
        widget.downloadDirectory ??
        Directory(
          p.join((await getTemporaryDirectory()).path, 'mangayomi_update'),
        );
    final workDir = await Directory(
      p.join(
        baseDir.path,
        DesktopUpdatePrefetcher.workDirName(
          version: widget.updateAvailable.version,
          commitSha: widget.updateAvailable.commitSha,
        ),
      ),
    ).create(recursive: true);
    final fileName = selection.asset.fileName.isNotEmpty
        ? selection.asset.fileName
        : 'Mangayomi-update';
    final file = File(p.join(workDir.path, fileName));

    final ok = await _fetchAssetWithResume(
      url: selection.asset.url,
      file: file,
      expectedSize: selection.asset.size,
      writeFailedMessage: l10n.update_desktop_write_failed,
    );
    if (!ok) return;

    if (mounted) {
      setState(() => _isInstalling = true);
    }
    final updater = widget.desktopUpdater ?? DesktopAppUpdater();
    try {
      final outcome = await updater.install(
        downloadedFile: file,
        selection: selection,
        workDir: workDir,
        onBeforeExit: () => _persistInstalledCommitForUpdate(),
      );
      if (!mounted) return;
      if (outcome == DesktopInstallOutcome.openedExternalInstaller) {
        botToast(l10n.update_desktop_opened_installer, second: 3);
      }
      if (outcome != DesktopInstallOutcome.restartingForUpdate) {
        await _persistInstalledCommitForUpdate();
      }
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e, stackTrace) {
      recordError(e, stack: stackTrace, source: 'download_file_screen');
      _fail(l10n.update_desktop_install_failed('$e'));
    }
  }

  Future<bool> _fetchAssetWithResume({
    required String url,
    required File file,
    required int expectedSize,
    required String writeFailedMessage,
  }) async {
    final l10n = context.l10n;
    final uri = Uri.parse(url);
    _prefetchCancelledByUser = false;
    final attached = DesktopUpdatePrefetcher.attachIfInFlight(file, _onProgress);
    if (attached != null) {
      _prefetchAttachment = attached;
      try {
        final ok = await attached.future;
        if (ok && await file.exists()) return mounted;
        if (!mounted || _prefetchCancelledByUser) return false;
      } catch (_) {
        if (!mounted || _prefetchCancelledByUser) return false;
        // Fall through to foreground resumable download if background prefetch failed.
      } finally {
        attached.detach();
        if (identical(_prefetchAttachment, attached)) {
          _prefetchAttachment = null;
        }
      }
    }

    final reused = await ResumableFileDownload.reuseExistingFile(
      client: _client,
      url: uri,
      file: file,
      expectedSize: expectedSize,
    );
    if (reused) return mounted;

    if (!mounted) return false;
    _received = 0;
    _progressStep = -1;
    final download = ResumableFileDownload(
      client: _client,
      url: uri,
      file: file,
    );
    _download = download;
    try {
      if (!await download.run(_onProgress)) return false;
    } on HttpException {
      rethrow;
    } on FileSystemException catch (e, stackTrace) {
      recordError(e, stack: stackTrace, source: 'download_file_screen');
      _fail(writeFailedMessage);
      return false;
    } catch (e, stackTrace) {
      recordError(e, stack: stackTrace, source: 'download_file_screen');
      _fail(l10n.update_network_error);
      return false;
    }
    return true;
  }

  Future<void> _persistInstalledCommitForUpdate() async {
    await recordInstalledCommit(
      version: widget.updateAvailable.version,
      commitSha: widget.updateAvailable.commitSha,
    );
  }

  void _onProgress(int received, int total) {
    if (!mounted) return;
    final step = total > 0 ? received * 1000 ~/ total : received ~/ 104858;
    if (step == _progressStep && total == _total) {
      _received = received;
      return;
    }
    setState(() {
      _progressStep = step;
      _received = received;
      _total = total;
    });
  }

  Future<void> _installApk(File file, AppLocalizations l10n) async {
    try {
      var status = await Permission.requestInstallPackages.status;
      if (!status.isGranted) {
        await Permission.requestInstallPackages.request();
      }
      await _persistInstalledCommitForUpdate();
      await ApkInstaller.installApk(file.path);
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e, stackTrace) {
      recordError(e, stack: stackTrace, source: 'download_file_screen');
      _fail(l10n.update_install_failed);
    }
  }

  Future<void> _launchInBrowser(Uri url) async {
    if (!await ExternalBrowser.open(url.toString())) {
      throw 'Could not launch $url';
    }
  }
}

class ApkInstaller {
  static const _platform = MethodChannel('com.kodjodevf.mangayomi.apk_install');
  static Future<void> installApk(String filePath) async {
    await _platform.invokeMethod('installApk', {'filePath': filePath});
  }
}
