import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/extension_server_release.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/extension_server_release_service.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/extension_server_utils.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/widgets/android_proxy_group.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/widgets/desktop_runtime_group.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/widgets/extension_server_actions_group.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/widgets/extension_server_status_group.dart';
import 'package:mangayomi/modules/more/settings/browse/extension_server/widgets/ios_runtime_group.dart';
import 'package:mangayomi/modules/more/settings/browse/providers/browse_state_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/extension_server_state.dart';
import 'package:mangayomi/services/fetch_sources_list.dart';
import 'package:mangayomi/services/m_extension_server.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:path/path.dart' as path;
import 'package:shiori/shiori.dart';

class ExtensionServerScreen extends ConsumerStatefulWidget {
  const ExtensionServerScreen({super.key});

  @override
  ConsumerState<ExtensionServerScreen> createState() =>
      _ExtensionServerScreenState();
}

class _ExtensionServerScreenState extends ConsumerState<ExtensionServerScreen> {
  /// The download under way, which outlives the screen that started it. A
  /// screen opened meanwhile shows it busy instead of offering a second
  /// one: both unpack into the same folder, and the second empties it while
  /// the first is unpacking.
  static Future<void>? _activeDownload;

  bool _isChecking = true;
  bool _isDownloading = false;
  bool _jreExists = false;
  bool _serverExists = false;
  int _totalBytes = 0;
  int _receivedBytes = 0;
  String _selectedInstallDirectory = '';
  String _jrePath = '';
  String _extensionServerPath = '';
  String _installedVersion = '';
  String _latestVersion = '';
  String _releaseCheckMessage = '';
  ExtensionServerRelease? _latestRelease;
  bool _runtimeRunning = false;
  bool _runtimeBusy = false;

  /// Linking the files of the chosen folder: walking it can take a while.
  bool _isLinking = false;

  /// Desktop: what answers at the saved address; null until first asked.
  ExtensionServerStatus? _serverStatus;

  @override
  void initState() {
    super.initState();
    final active = _activeDownload;
    if (active != null) {
      _isDownloading = true;
      // Its own screen, gone, refreshes nothing: this one does.
      active.whenComplete(() {
        if (!mounted) return;
        _setDownloadState(isDownloading: false);
        unawaited(_refreshStatus());
        unawaited(_refreshRuntimeStatus());
      }).ignore();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_refreshStatus());
      unawaited(_refreshRuntimeStatus());
    });
  }

  bool get _requiresJre => !Platform.isIOS;

  bool get _showExtensionServerSection => !isMobile;

  bool get _showAndroidProxyServerSection => isMobile;

  bool get _showDesktopAdvancedMExtensionServerSection => isDesktop;

  bool get _isInstalled => _serverExists && (!_requiresJre || _jreExists);

  bool get _hasUpdateAvailable =>
      _isInstalled &&
      _latestRelease != null &&
      compareVersions(_installedVersion, _latestRelease!.version) < 0;

  bool get _canDownloadOrUpdate =>
      !_isDownloading &&
      _latestRelease != null &&
      (!_isInstalled || _hasUpdateAvailable);

  bool get _canDetectFilesInSelectedFolder =>
      !_isLinking && (!_requiresJre || _selectedInstallDirectory.isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final androidProxyServer = ref.watch(androidProxyServerStateProvider);
    final actionLabel = !_isInstalled
        ? l10n.download
        : (_hasUpdateAvailable ? l10n.update_files : l10n.up_to_date);
    final actionIcon = _isInstalled && _hasUpdateAvailable
        ? Symbols.system_update_alt_rounded
        : (_isInstalled
              ? Symbols.check_circle_rounded
              : Symbols.download_rounded);
    final statusLabel = _isChecking
        ? l10n.checking_files
        : (_isInstalled ? l10n.files_installed : l10n.files_missing);
    final versions = [
      if (_installedVersion.isNotEmpty) _installedVersion,
      if (_latestVersion.isNotEmpty && _latestVersion != _installedVersion)
        '→ $_latestVersion',
    ].join(' ');

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _showExtensionServerSection
              ? l10n.android_proxy_server_mihon
              : l10n.android_proxy_server,
        ),
      ),
      body: ListView(
        padding: EdgeInsets.only(bottom: ShioriSpace.s24).add(tvPageInsets),
        children: [
          if (_showExtensionServerSection) ...[
            _intro(
              _requiresJre
                  ? l10n.extension_server_intro_with_jre
                  : l10n.extension_server_intro_ios,
            ),
            ExtensionServerActionsGroup(
              isChecking: _isChecking,
              isInstalled: _isInstalled,
              statusLabel: statusLabel,
              versions: versions,
              isDownloading: _isDownloading,
              // The server's row too: a file swapped by hand shows there.
              onRefreshStatus: () {
                unawaited(_refreshStatus());
                unawaited(_refreshRuntimeStatus());
              },
              canDownloadOrUpdate: _canDownloadOrUpdate,
              onDownloadOrUpdate: _downloadOrUpdate,
              actionIcon: actionIcon,
              actionLabel: actionLabel,
              totalBytes: _totalBytes,
              receivedBytes: _receivedBytes,
              selectedInstallDirectory: _selectedInstallDirectory,
              requiresJre: _requiresJre,
              onChooseInstallDirectory: _chooseInstallDirectory,
              canDetectFilesInSelectedFolder: _canDetectFilesInSelectedFolder,
              onUseExistingLocation: _useExistingLocation,
            ),
            ExtensionServerStatusGroup(
              requiresJre: _requiresJre,
              jrePath: _jrePath,
              jreExists: _jreExists,
              extensionServerPath: _extensionServerPath,
              serverExists: _serverExists,
              installedVersion: _installedVersion,
              latestVersion: _latestVersion,
              releaseCheckMessage: _releaseCheckMessage,
            ),
            if (isDesktop && _serverStatus != null)
              DesktopRuntimeGroup(
                status: _serverStatus!,
                busy: _runtimeBusy,
                onRestart: _restartDesktopServer,
                onToggle: _toggleDesktopServer,
              ),
          ],
          if (_showAndroidProxySectionOrAdvanced)
            AndroidProxyGroup(
              title: _showAndroidProxyServerSection
                  ? l10n.android_proxy_server
                  : l10n.advanced,
              androidProxyServer: androidProxyServer,
            ),
          if (_showAndroidProxyServerSection && Platform.isIOS)
            IosRuntimeGroup(
              runtimeRunning: _runtimeRunning,
              runtimeBusy: _runtimeBusy,
              onToggleRuntime: _toggleRuntime,
            ),
        ],
      ),
    );
  }

  bool get _showAndroidProxySectionOrAdvanced =>
      _showAndroidProxyServerSection ||
      _showDesktopAdvancedMExtensionServerSection;

  Widget _intro(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(
      ShioriSpace.s16,
      ShioriSpace.s16,
      ShioriSpace.s16,
      0,
    ),
    child: Text(text, style: context.shiori.caption),
  );

  Future<void> _refreshStatus() async {
    // Also called after a download the screen was left during.
    if (!mounted) return;
    if (!_showExtensionServerSection) {
      _setCheckingState(false);
      return;
    }
    final l10n = l10nLocalizations(context)!;
    _setCheckingState(true);
    try {
      final configuredPaths = _readConfiguredPaths();
      final fileState = await _resolveFileState(configuredPaths);
      final releaseState = await _resolveLatestReleaseState(l10n, fileState);
      if (!mounted) return;
      final selectedInstallDirectory = await _resolveSelectedInstallDirectory(
        configuredPaths,
      );
      _applyStatusState(
        selectedInstallDirectory: selectedInstallDirectory,
        configuredPaths: configuredPaths,
        fileState: fileState,
        releaseState: releaseState,
      );
    } on FileSystemException {
      _applyStatusFailure(l10n.could_not_check_proxy_server_updates);
    } catch (error, stack) {
      CrashReports.record(
        source: 'ExtensionServerStatus',
        error: error,
        stack: stack,
      );
      _applyStatusFailure(l10n.could_not_check_proxy_server_updates);
    }
  }

  void _applyStatusFailure(String message) {
    if (!mounted) return;
    setState(() {
      _isChecking = false;
      _releaseCheckMessage = message;
    });
  }

  /// The server for an action that must finish even if the screen is left
  /// meanwhile: a start saves the new address through this, and a widget's
  /// ref cannot be read once the widget is gone.
  MExtensionServerPlatform get _detachedServer => MExtensionServerPlatform(
    ProviderScope.containerOf(context, listen: false),
  );

  Future<void> _restartDesktopServer() async {
    final l10n = l10nLocalizations(context)!;
    final server = _detachedServer;
    setState(() => _runtimeBusy = true);
    final running = await server.restart();
    final status = await server.status();
    final port = status.port;
    if (running && port != null) {
      botToast(
        l10n.extension_server_restarted(port),
        tone: ShioriToastTone.success,
        second: 3,
      );
    } else {
      botToast(
        l10n.extension_server_start_failed,
        tone: ShioriToastTone.error,
        second: 5,
      );
    }
    _applyServerStatus(status);
  }

  // Stopping is taken back by starting, so it asks nothing first.
  Future<void> _toggleDesktopServer() async {
    final l10n = l10nLocalizations(context)!;
    final server = _detachedServer;
    final wasRunning = _serverStatus?.running ?? false;
    setState(() => _runtimeBusy = true);
    if (wasRunning) {
      await server.stop();
    } else {
      await server.startServer();
    }
    final status = await server.status();
    if (!wasRunning && !status.running) {
      botToast(
        l10n.extension_server_start_failed,
        tone: ShioriToastTone.error,
        second: 5,
      );
    } else if (wasRunning && status.running) {
      // A leftover on Windows can only be asked to stop, and one without
      // "/stop" keeps running: the row alone kept saying so without a word.
      botToast(
        l10n.extension_server_stop_failed,
        tone: ShioriToastTone.error,
        second: 5,
      );
    }
    _applyServerStatus(status);
  }

  void _applyServerStatus(ExtensionServerStatus status) {
    if (!mounted) return;
    setState(() {
      _serverStatus = status;
      _runtimeBusy = false;
    });
  }

  Future<void> _refreshRuntimeStatus() async {
    if (isDesktop) {
      final status = await _detachedServer.status();
      if (mounted) setState(() => _serverStatus = status);
      return;
    }
    if (!Platform.isIOS) return;
    var running = false;
    try {
      running = await _detachedServer.checkLocalServer();
    } catch (_) {
      // A missing local runtime is a stopped server.
    }
    if (mounted) setState(() => _runtimeRunning = running);
  }

  Future<void> _toggleRuntime() async {
    // Taken before the first await: the start saves the new address through
    // it, which the widget's ref cannot once the screen is left.
    final server = _detachedServer;
    setState(() => _runtimeBusy = true);
    if (_runtimeRunning) {
      await server.stopServer();
    } else {
      await server.startServer(forceLocal: true);
    }
    final running = await server.checkLocalServer();
    if (mounted) {
      setState(() {
        _runtimeRunning = running;
        _runtimeBusy = false;
      });
    }
  }

  // One at a time across screens (see _activeDownload).
  Future<void> _downloadOrUpdate() => _activeDownload ??= _download()
      .whenComplete(() => _activeDownload = null);

  Future<void> _download() async {
    final l10n = l10nLocalizations(context)!;
    final release = _validateDownloadAction(l10n);
    if (release == null) return;
    // The download takes a while and the screen can be left meanwhile: the
    // server is stopped and started again through this, not the ref.
    final server = _detachedServer;
    _setDownloadState(isDownloading: true, receivedBytes: 0, totalBytes: 0);
    final tempDir = await Directory.systemTemp.createTemp('extension-server-');
    final bundleZip = File(path.join(tempDir.path, release.assetName));
    final wasInstalled = _isInstalled;
    try {
      await ExtensionServerReleaseService.downloadBundle(
        release: release,
        destinationZip: bundleZip,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
          });
        },
      );
      final installDir = await _resolveInstallDirectory();
      await server.stopServer();
      await _installDownloadedBundle(bundleZip, installDir, l10n);
      await _startServerAndRefresh(server);
      botToast(l10n.extension_server_files_ready);
    } catch (e) {
      if (wasInstalled) {
        await _startServerAndRefresh(server);
      } else {
        await _refreshStatus();
      }
      botToast(e.toString(), second: 5);
    } finally {
      // First, and the cleanup's own failure kept to itself: a temp file
      // Windows still holds made the screen say "downloading" for good.
      _setDownloadState(isDownloading: false);
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } on FileSystemException catch (e, s) {
        CrashReports.record(
          source: 'ExtensionServerDownload',
          error: e,
          stack: s,
        );
      }
    }
  }

  Future<void> _chooseInstallDirectory() async {
    final l10n = l10nLocalizations(context)!;
    if (!_requiresJre) {
      botToast(l10n.ios_extension_server_import_hint, second: 5);
      return;
    }
    final initialDirectory = _selectedInstallDirectory.isNotEmpty
        ? _selectedInstallDirectory
        : (await _defaultInstallDirectory()).path;
    final selectedDirectory = await FilePicker.getDirectoryPath(
      dialogTitle: l10n.select_extension_server_folder,
      initialDirectory: initialDirectory,
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    );
    if (!mounted || selectedDirectory == null || selectedDirectory.isEmpty) {
      return;
    }
    setState(() {
      _selectedInstallDirectory = selectedDirectory;
    });
  }

  Future<void> _useExistingLocation() async {
    // Taken before the first await, as for a download: the server is
    // started again after the folder is walked, which the screen may be
    // left during.
    final server = _detachedServer;
    setState(() => _isLinking = true);
    try {
      if (Platform.isIOS) {
        await _importExistingIosJar(server);
      } else {
        await _linkExistingLocation(server);
      }
    } on FileSystemException catch (e) {
      // Called from a tap: unless told here, nothing said why it did nothing.
      botToast(e.toString(), second: 5);
    } finally {
      if (mounted) setState(() => _isLinking = false);
    }
  }

  Future<void> _linkExistingLocation(MExtensionServerPlatform server) async {
    final l10n = l10nLocalizations(context)!;
    final installDir = await _selectedInstallDirectoryOrNull();
    if (installDir == null || !await installDir.exists()) {
      botToast(l10n.selected_folder_does_not_exist, second: 5);
      return;
    }
    final resolvedPaths = await _resolvePathsInDirectory(installDir);
    if (!_hasResolvedPaths(resolvedPaths)) {
      botToast(
        l10n.no_extension_server_files_found_in_selected_folder,
        second: 5,
      );
      return;
    }
    await _persistResolvedPaths(resolvedPaths, installDir.path);
    await _restartServerAndRefresh(server);
    botToast(l10n.extension_server_files_linked);
  }

  Future<void> _importExistingIosJar(MExtensionServerPlatform server) async {
    final l10n = l10nLocalizations(context)!;
    final sourceFile = await _pickIosJarFile(l10n);
    if (sourceFile == null) return;
    if (!await sourceFile.exists()) {
      botToast(l10n.selected_file_could_not_be_accessed, second: 5);
      return;
    }
    final installDir = await _defaultInstallDirectory();
    await installDir.create(recursive: true);
    final targetFile = File(
      path.join(installDir.path, path.basename(sourceFile.path)),
    );
    await sourceFile.copy(targetFile.path);
    await _saveResolvedPaths(
      jrePath: '',
      extensionServerPath: targetFile.path,
      installDirectory: installDir.path,
    );
    await _restartServerAndRefresh(server);
    botToast(l10n.extension_server_jar_imported);
  }

  Future<void> _saveResolvedPaths({
    required String? jrePath,
    required String extensionServerPath,
    required String installDirectory,
  }) async {
    settingsRepository.update(
      (s) => s
        ..jrePath = jrePath
        ..extensionServerPath = extensionServerPath,
    );
    if (mounted) {
      setState(() {
        _selectedInstallDirectory = installDirectory;
      });
    } else {
      _selectedInstallDirectory = installDirectory;
    }
  }

  Future<Directory> _resolveInstallDirectory() async {
    if (Platform.isIOS) {
      return _defaultInstallDirectory();
    }
    if (_selectedInstallDirectory.isNotEmpty) {
      return Directory(_selectedInstallDirectory);
    }
    return _defaultInstallDirectory();
  }

  Future<Directory> _defaultInstallDirectory() async {
    final provider = StorageProvider();
    return provider.getExtensionServerDirectory();
  }

  void _setCheckingState(bool value) {
    if (!mounted) return;
    setState(() {
      _isChecking = value;
    });
  }

  void _setDownloadState({
    required bool isDownloading,
    int? receivedBytes,
    int? totalBytes,
  }) {
    if (!mounted) return;
    setState(() {
      _isDownloading = isDownloading;
      if (receivedBytes != null) {
        _receivedBytes = receivedBytes;
      }
      if (totalBytes != null) {
        _totalBytes = totalBytes;
      }
    });
  }

  _ConfiguredPaths _readConfiguredPaths() {
    final settings = settingsRepository.currentOrNull;
    return _ConfiguredPaths(
      jrePath: settings?.jrePath ?? '',
      extensionServerPath: settings?.extensionServerPath ?? '',
    );
  }

  Future<_ResolvedFileState> _resolveFileState(_ConfiguredPaths paths) async {
    final jreExists = !_requiresJre
        ? true
        : (paths.jrePath.isNotEmpty && await File(paths.jrePath).exists());
    final serverExists =
        paths.extensionServerPath.isNotEmpty &&
        await File(paths.extensionServerPath).exists();
    final isInstalled = serverExists && (!_requiresJre || jreExists);
    return _ResolvedFileState(
      jreExists: jreExists,
      serverExists: serverExists,
      installedVersion: isInstalled
          ? resolveInstalledExtensionServerVersion(paths.extensionServerPath)
          : '',
    );
  }

  Future<_LatestReleaseState> _resolveLatestReleaseState(
    dynamic l10n,
    _ResolvedFileState fileState,
  ) async {
    try {
      final latestRelease =
          await ExtensionServerReleaseService.fetchLatestRelease();
      return _LatestReleaseState(
        latestRelease: latestRelease,
        latestVersion: latestRelease?.version ?? '',
        releaseCheckMessage: _releaseMessageFor(fileState, latestRelease, l10n),
      );
    } catch (_) {
      return _LatestReleaseState(
        latestRelease: null,
        latestVersion: '',
        releaseCheckMessage: l10n.could_not_check_proxy_server_updates,
      );
    }
  }

  String _releaseMessageFor(
    _ResolvedFileState fileState,
    ExtensionServerRelease? latestRelease,
    dynamic l10n,
  ) {
    if (!fileState.isInstalled || latestRelease == null) {
      return '';
    }
    return compareVersions(fileState.installedVersion, latestRelease.version) >=
            0
        ? l10n.no_newer_proxy_server_release_available
        : '';
  }

  Future<String> _resolveSelectedInstallDirectory(
    _ConfiguredPaths paths,
  ) async {
    if (Platform.isIOS) {
      return (await _defaultInstallDirectory()).path;
    }
    return extensionServerDirectoryFromPaths(
          jrePath: paths.jrePath,
          extensionServerPath: paths.extensionServerPath,
        ) ??
        '';
  }

  void _applyStatusState({
    required String selectedInstallDirectory,
    required _ConfiguredPaths configuredPaths,
    required _ResolvedFileState fileState,
    required _LatestReleaseState releaseState,
  }) {
    setState(() {
      _selectedInstallDirectory = selectedInstallDirectory;
      _jrePath = configuredPaths.jrePath;
      _extensionServerPath = configuredPaths.extensionServerPath;
      _installedVersion = fileState.installedVersion;
      _latestVersion = releaseState.latestVersion;
      _latestRelease = releaseState.latestRelease;
      _releaseCheckMessage = releaseState.releaseCheckMessage;
      _jreExists = fileState.jreExists;
      _serverExists = fileState.serverExists;
      _isChecking = false;
    });
  }

  ExtensionServerRelease? _validateDownloadAction(dynamic l10n) {
    final release = _latestRelease;
    if (release == null) {
      botToast(l10n.no_extension_server_bundle_available_for_this_platform);
      return null;
    }
    if (_isInstalled && !_hasUpdateAvailable) {
      botToast(l10n.no_newer_proxy_server_release_available);
      return null;
    }
    return release;
  }

  Future<void> _installDownloadedBundle(
    File bundleZip,
    Directory chosenDir,
    dynamic l10n,
  ) async {
    final installDir =
        await ExtensionServerReleaseService.prepareInstallDirectory(
          chosenDir,
          appDirectory: await _defaultInstallDirectory(),
        );
    await ExtensionServerReleaseService.extractArchive(bundleZip, installDir);
    final resolvedPaths = await _resolvePathsInDirectory(installDir);
    if (!_hasResolvedPaths(resolvedPaths)) {
      throw Exception(l10n.downloaded_bundle_missing_expected_files);
    }
    await _persistResolvedPaths(resolvedPaths, installDir.path);
  }

  Future<_ResolvedPaths> _resolvePathsInDirectory(Directory installDir) async {
    return _ResolvedPaths(
      jrePath: await findExtensionServerJavaExecutable(installDir),
      extensionServerPath: await findExtensionServerJar(installDir),
    );
  }

  bool _hasResolvedPaths(_ResolvedPaths paths) {
    return (!_requiresJre || paths.jrePath != null) &&
        paths.extensionServerPath != null;
  }

  Future<void> _persistResolvedPaths(
    _ResolvedPaths paths,
    String installDirectory,
  ) async {
    if (_requiresJre && !Platform.isWindows) {
      await Process.run('chmod', ['+x', paths.jrePath!]);
    }
    await _saveResolvedPaths(
      jrePath: _requiresJre ? paths.jrePath : '',
      extensionServerPath: paths.extensionServerPath!,
      installDirectory: installDirectory,
    );
  }

  Future<void> _restartServerAndRefresh(MExtensionServerPlatform server) async {
    await server.stopServer();
    await _startServerAndRefresh(server);
  }

  Future<void> _startServerAndRefresh(MExtensionServerPlatform server) async {
    await server.startServer();
    // Not behind the files' refresh, which waits on the release check.
    if (mounted) unawaited(_refreshRuntimeStatus());
    await _refreshStatus();
  }

  Future<Directory?> _selectedInstallDirectoryOrNull() async {
    if (_selectedInstallDirectory.isEmpty) {
      return null;
    }
    return Directory(_selectedInstallDirectory);
  }

  Future<File?> _pickIosJarFile(dynamic l10n) async {
    final file = await FilePicker.pickFile(
      dialogTitle: l10n.select_extension_server_jar,
      type: FileType.custom,
      allowedExtensions: const ['jar'],
    );
    final filePath = file?.path;
    if (filePath == null || filePath.isEmpty) {
      return null;
    }
    return File(filePath);
  }
}

class _ConfiguredPaths {
  final String jrePath;
  final String extensionServerPath;

  const _ConfiguredPaths({
    required this.jrePath,
    required this.extensionServerPath,
  });
}

class _ResolvedFileState {
  final bool jreExists;
  final bool serverExists;
  final String installedVersion;

  const _ResolvedFileState({
    required this.jreExists,
    required this.serverExists,
    required this.installedVersion,
  });

  bool get isInstalled => serverExists && jreExists;
}

class _LatestReleaseState {
  final ExtensionServerRelease? latestRelease;
  final String latestVersion;
  final String releaseCheckMessage;

  const _LatestReleaseState({
    required this.latestRelease,
    required this.latestVersion,
    required this.releaseCheckMessage,
  });
}

class _ResolvedPaths {
  final String? jrePath;
  final String? extensionServerPath;

  const _ResolvedPaths({
    required this.jrePath,
    required this.extensionServerPath,
  });
}
