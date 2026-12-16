import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mangayomi/services/app_update/desktop_app_updater.dart';
import 'package:mangayomi/services/app_update/github_update_service.dart';
import 'package:path/path.dart' as p;

/// Progress stage of an in-app desktop source update.
enum SourceUpdateStage {
  downloadingSource,
  extractingSource,
  fetchingDependencies,
  buildingApp,
  installing,
}

/// Progress snapshot reported while updating from a GitHub commit in-app.
class SourceUpdateProgress {
  const SourceUpdateProgress({
    required this.stage,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.detail,
  });

  final SourceUpdateStage stage;
  final int receivedBytes;
  final int totalBytes;
  final String? detail;
}

/// Exception thrown when the user cancels an in-app source update.
class SourceUpdateCancelledException implements Exception {
  const SourceUpdateCancelledException();

  @override
  String toString() => 'Source update cancelled';
}

/// Process starter signature for streaming, cancellable build commands.
typedef BuildProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
      bool runInShell,
    });

/// Updates a desktop build to a specific GitHub commit and swaps + restarts the
/// running app in-place via [DesktopAppUpdater].
///
/// When [useIncrementalGitCache] is enabled (default when `git` is available
/// and no custom HTTP test client is injected), reuses a persistent git
/// checkout and warm Flutter/Xcode/Cargo build cache so updates fetch only
/// changed git objects and recompile incrementally instead of doing a cold
/// build from a throwaway temp archive every time.
class DesktopSourceUpdater {
  DesktopSourceUpdater({
    this.client,
    DesktopAppUpdater? desktopUpdater,
    BuildProcessStarter? startProcess,
    ProcessRunner? runProcess,
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
    bool? isMacOS,
    bool? isWindows,
    bool? isLinux,
    bool? useIncrementalGitCache,
    this.cacheRootDir,
  }) : _desktopUpdater = desktopUpdater ?? DesktopAppUpdater(),
       _startProcess = startProcess ?? _defaultStartProcess,
       _runProcess = runProcess ?? _defaultRunProcess,
       _environment = environment ?? Platform.environment,
       _fileExists = fileExists ?? ((path) => File(path).existsSync()),
       _isMacOS = isMacOS ?? Platform.isMacOS,
       _isWindows = isWindows ?? Platform.isWindows,
       _isLinux = isLinux ?? Platform.isLinux,
       _useIncrementalGitCache = useIncrementalGitCache ?? (client == null);

  final http.Client? client;
  final DesktopAppUpdater _desktopUpdater;
  final BuildProcessStarter _startProcess;
  final ProcessRunner _runProcess;
  final Map<String, String> _environment;
  final bool Function(String path) _fileExists;
  final bool _isMacOS;
  final bool _isWindows;
  final bool _isLinux;
  final bool _useIncrementalGitCache;
  final Directory? cacheRootDir;

  Process? _activeProcess;
  http.Client? _ownedClient;
  bool _cancelled = false;

  static bool get _isFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  static bool get isSupportedPlatform =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  static Future<Process> _defaultStartProcess(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool runInShell = false,
  }) => Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    environment: environment,
    runInShell: runInShell,
  );

  static Future<ProcessResult> _defaultRunProcess(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) => Process.run(executable, arguments, workingDirectory: workingDirectory);

  /// Locates the local `flutter` executable across `FLUTTER_ROOT`, `PATH`, and
  /// common SDK install directories (important when launched as a macOS `.app`
  /// bundle without shell rc files).
  static String? findFlutterExecutable({
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
    bool? isWindows,
  }) {
    final env = environment ?? Platform.environment;
    final exists = fileExists ?? ((path) => File(path).existsSync());
    final win = isWindows ?? Platform.isWindows;
    final binName = win ? 'flutter.bat' : 'flutter';
    final candidates = <String>[];

    final flutterRoot = (env['FLUTTER_ROOT'] ?? '').trim();
    if (flutterRoot.isNotEmpty) {
      candidates.add(p.join(flutterRoot, 'bin', binName));
    }

    final rawPath = env['PATH'] ?? '';
    final pathSep = win ? ';' : ':';
    for (final dir in rawPath.split(pathSep)) {
      final clean = dir.trim();
      if (clean.isNotEmpty) {
        candidates.add(p.join(clean, binName));
      }
    }

    final home = (env['HOME'] ?? env['USERPROFILE'] ?? '').trim();
    if (win) {
      if (home.isNotEmpty) {
        candidates.addAll([
          p.join(home, 'development', 'flutter', 'bin', binName),
          p.join(home, 'flutter', 'bin', binName),
          p.join(home, 'fvm', 'default', 'bin', binName),
        ]);
      }
      candidates.addAll([
        r'C:\src\flutter\bin\flutter.bat',
        r'C:\flutter\bin\flutter.bat',
      ]);
    } else {
      if (home.isNotEmpty) {
        candidates.addAll([
          p.join(home, 'development', 'flutter', 'bin', binName),
          p.join(home, 'flutter', 'bin', binName),
          p.join(home, 'fvm', 'default', 'bin', binName),
          p.join(home, '.fvm', 'default', 'bin', binName),
          p.join(home, 'snap', 'flutter', 'common', 'flutter', 'bin', binName),
        ]);
      }
      candidates.addAll([
        '/opt/homebrew/bin/flutter',
        '/usr/local/bin/flutter',
        '/opt/flutter/bin/flutter',
      ]);
    }

    final seen = <String>{};
    for (final candidate in candidates) {
      if (!seen.add(candidate)) continue;
      if (exists(candidate)) return candidate;
    }
    return null;
  }

  /// Whether this desktop installation can build and install a commit locally
  /// without opening GitHub in the browser.
  static bool canBuildLocally({
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
    bool? isMacOS,
    bool? isWindows,
    bool? isLinux,
    bool allowInTests = false,
  }) {
    if (!allowInTests && _isFlutterTest) return false;
    final supported =
        (isMacOS ?? Platform.isMacOS) ||
        (isWindows ?? Platform.isWindows) ||
        (isLinux ?? Platform.isLinux);
    if (!supported) return false;
    return findFlutterExecutable(
          environment: environment,
          fileExists: fileExists,
          isWindows: isWindows,
        ) !=
        null;
  }

  /// Constructs an enriched environment with Flutter, Rust (`~/.cargo/bin`),
  /// Homebrew (`pod`), optional persistent `CARGO_TARGET_DIR`, and UTF-8 locale
  /// so GUI-launched builds succeed and stay warm across updates.
  static Map<String, String> buildEnvironment({
    required String flutterExecutable,
    Map<String, String>? baseEnvironment,
    bool? isWindows,
    String? cargoTargetDir,
  }) {
    final win = isWindows ?? Platform.isWindows;
    final env = Map<String, String>.from(
      baseEnvironment ?? Platform.environment,
    );
    final sep = win ? ';' : ':';
    final home = (env['HOME'] ?? env['USERPROFILE'] ?? '').trim();
    final extraPaths = <String>[
      p.dirname(flutterExecutable),
      if (!win && home.isNotEmpty) p.join(home, '.cargo', 'bin'),
      if (win && home.isNotEmpty) p.join(home, '.cargo', 'bin'),
      if (!win) ...[
        '/opt/homebrew/bin',
        '/opt/homebrew/sbin',
        '/usr/local/bin',
        '/usr/bin',
        '/bin',
        '/usr/sbin',
        '/sbin',
      ],
    ];
    final existing = (env['PATH'] ?? '')
        .split(sep)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    final merged = <String>[];
    final seen = <String>{};
    for (final entry in [...extraPaths, ...existing]) {
      if (entry.isNotEmpty && seen.add(entry)) {
        merged.add(entry);
      }
    }
    env['PATH'] = merged.join(sep);
    if (!win) {
      env.putIfAbsent('LANG', () => 'en_US.UTF-8');
      env.putIfAbsent('LC_ALL', () => 'en_US.UTF-8');
    }
    if (cargoTargetDir != null && cargoTargetDir.trim().isNotEmpty) {
      env.putIfAbsent('CARGO_TARGET_DIR', () => cargoTargetDir.trim());
    }
    return env;
  }

  /// Resolves the persistent cache directory used to keep git checkouts,
  /// Flutter build outputs, CocoaPods, and Cargo target artifacts warm across
  /// commit updates.
  static Directory? resolvePersistentCacheDir({
    Map<String, String>? environment,
    bool? isWindows,
  }) {
    final env = environment ?? Platform.environment;
    final win = isWindows ?? Platform.isWindows;
    if (win) {
      final localAppData = (env['LOCALAPPDATA'] ?? env['APPDATA'] ?? '').trim();
      if (localAppData.isEmpty) return null;
      return Directory(p.join(localAppData, 'mangayomi', 'source_builds'));
    }
    final xdgCache = (env['XDG_CACHE_HOME'] ?? '').trim();
    if (xdgCache.isNotEmpty) {
      return Directory(p.join(xdgCache, 'mangayomi', 'source_builds'));
    }
    final home = (env['HOME'] ?? '').trim();
    if (home.isEmpty) return null;
    return Directory(p.join(home, '.cache', 'mangayomi', 'source_builds'));
  }

  /// Sanitizes `owner/repo` into a filesystem-safe cache folder name.
  static String repoCacheKey(GitHubRepoSpec repo) {
    final raw = '${repo.owner}_${repo.repo}'.toLowerCase();
    return raw.replaceAll(RegExp(r'[^a-z0-9._-]'), '_');
  }

  /// Cancels an active download or build process cleanly.
  Future<void> cancel() async {
    _cancelled = true;
    _ownedClient?.close();
    _ownedClient = null;
    final proc = _activeProcess;
    _activeProcess = null;
    if (proc != null) {
      proc.kill(ProcessSignal.sigterm);
    }
  }

  /// Fetches or downloads [commitSha] from [repo], compiles the release desktop
  /// bundle (incrementally when persistent git cache is available), and
  /// installs + restarts the running application in-place.
  Future<DesktopInstallOutcome> updateToCommit({
    required GitHubRepoSpec repo,
    required String commitSha,
    required Directory workDir,
    required void Function(SourceUpdateProgress progress) onProgress,
    Future<void> Function(String? builtVersion)? onBeforeExit,
  }) async {
    _cancelled = false;
    final flutter = findFlutterExecutable(
      environment: _environment,
      fileExists: _fileExists,
      isWindows: _isWindows,
    );
    if (flutter == null) {
      throw StateError(
        'Flutter SDK not found. Install Flutter or add it to PATH to build commit updates in-app.',
      );
    }

    final persistentCache = _useIncrementalGitCache
        ? (cacheRootDir ??
              resolvePersistentCacheDir(
                environment: _environment,
                isWindows: _isWindows,
              ))
        : null;
    final cargoTargetDir = persistentCache != null
        ? p.join(persistentCache.path, 'cargo_target')
        : null;

    final env = buildEnvironment(
      flutterExecutable: flutter,
      baseEnvironment: _environment,
      isWindows: _isWindows,
      cargoTargetDir: cargoTargetDir,
    );

    await workDir.create(recursive: true);
    final archiveFile = File(
      p.join(workDir.path, _isWindows ? 'source.zip' : 'source.tar.gz'),
    );
    final extractDir = Directory(p.join(workDir.path, 'source'));

    var installed = false;
    var usedPersistentCheckout = false;
    try {
      Directory? projectDir;

      if (persistentCache != null) {
        onProgress(
          const SourceUpdateProgress(
            stage: SourceUpdateStage.downloadingSource,
          ),
        );
        projectDir = await _prepareIncrementalGitCheckout(
          repo: repo,
          commitSha: commitSha,
          cacheRoot: persistentCache,
          environment: env,
        );
        _checkCancelled();
        if (projectDir != null) {
          usedPersistentCheckout = true;
        }
      }

      if (projectDir == null) {
        onProgress(
          const SourceUpdateProgress(
            stage: SourceUpdateStage.downloadingSource,
          ),
        );
        final archiveUri = repo.sourceArchiveUri(commitSha, zip: _isWindows);
        await _downloadArchive(
          uri: archiveUri,
          destination: archiveFile,
          onProgress: (received, total) {
            onProgress(
              SourceUpdateProgress(
                stage: SourceUpdateStage.downloadingSource,
                receivedBytes: received,
                totalBytes: total,
              ),
            );
          },
        );
        _checkCancelled();

        onProgress(
          const SourceUpdateProgress(
            stage: SourceUpdateStage.extractingSource,
          ),
        );
        if (extractDir.existsSync()) {
          await extractDir.delete(recursive: true);
        }
        await extractDir.create(recursive: true);
        if (_isWindows) {
          await DesktopAppUpdater.extractZipSecure(archiveFile, extractDir);
        } else {
          final tar = await _runProcess('tar', [
            '-xzf',
            archiveFile.path,
            '-C',
            extractDir.path,
          ]);
          if (tar.exitCode != 0) {
            throw ProcessException(
              'tar',
              ['-xzf', archiveFile.path],
              '${tar.stderr}'.trim().isEmpty
                  ? 'Failed to extract source archive'
                  : '${tar.stderr}'.trim(),
              tar.exitCode,
            );
          }
        }
        _checkCancelled();

        projectDir = _findProjectRoot(extractDir);
        if (projectDir == null) {
          throw const FileSystemException(
            'Downloaded archive does not contain a Flutter project (pubspec.yaml)',
          );
        }
      }

      final builtVersion = readPubspecVersion(
        File(p.join(projectDir.path, 'pubspec.yaml')),
      );

      onProgress(
        const SourceUpdateProgress(
          stage: SourceUpdateStage.fetchingDependencies,
        ),
      );
      await _ensureDependencies(
        flutter: flutter,
        projectDir: projectDir,
        environment: env,
        allowSkipIfUnchanged: usedPersistentCheckout,
      );
      _checkCancelled();

      onProgress(
        const SourceUpdateProgress(stage: SourceUpdateStage.buildingApp),
      );
      final targetPlatform = _isMacOS
          ? 'macos'
          : (_isWindows ? 'windows' : 'linux');
      final buildArgs = [
        'build',
        targetPlatform,
        '--release',
        '--dart-define=GIT_COMMIT=$commitSha',
        '--dart-define=GIT_BRANCH=${repo.branch}',
        '--dart-define=BUILD_REPO=${repo.slug}',
      ];

      try {
        await _runBuildCommand(
          flutter,
          buildArgs,
          workingDirectory: projectDir.path,
          environment: env,
        );
      } catch (error) {
        // Fresh macOS tarballs occasionally fail on stale Podfile.lock; try
        // refreshing pods once before surfacing the error.
        if (_isMacOS &&
            !_cancelled &&
            error.toString().toLowerCase().contains('pod')) {
          final macosDir = Directory(p.join(projectDir.path, 'macos'));
          if (macosDir.existsSync()) {
            await _runBuildCommand(
              'pod',
              const ['update'],
              workingDirectory: macosDir.path,
              environment: env,
            );
            _checkCancelled();
            await _runBuildCommand(
              flutter,
              buildArgs,
              workingDirectory: projectDir.path,
              environment: env,
            );
          } else {
            rethrow;
          }
        } else {
          rethrow;
        }
      }
      _checkCancelled();

      final builtBundle = _findBuiltBundle(projectDir);
      if (builtBundle == null) {
        throw const FileSystemException(
          'Flutter build finished without producing an installable desktop bundle',
        );
      }

      onProgress(
        const SourceUpdateProgress(stage: SourceUpdateStage.installing),
      );
      final outcome = await _desktopUpdater.installFromBuiltBundle(
        builtBundleDir: builtBundle,
        workDir: workDir,
        onBeforeExit: onBeforeExit == null
            ? null
            : () => onBeforeExit(builtVersion),
        isMacOS: _isMacOS,
        isWindows: _isWindows,
        isLinux: _isLinux,
      );
      installed = true;
      return outcome;
    } finally {
      if (!installed) {
        // Clean up temporary tarball artifacts after cancel/failure, while
        // preserving persistent incremental git/build caches for the next try.
        try {
          if (archiveFile.existsSync()) await archiveFile.delete();
        } catch (_) {}
        if (!usedPersistentCheckout) {
          try {
            if (extractDir.existsSync()) {
              await extractDir.delete(recursive: true);
            }
          } catch (_) {}
        }
      }
    }
  }

  /// Prepares or incrementally updates a persistent git checkout for [repo] at
  /// [commitSha], preserving `build/`, `macos/Pods/`, `.dart_tool/`, and Cargo
  /// caches. Returns `null` if git is unavailable or fetching fails so the
  /// caller seamlessly falls back to tarball download.
  Future<Directory?> _prepareIncrementalGitCheckout({
    required GitHubRepoSpec repo,
    required String commitSha,
    required Directory cacheRoot,
    required Map<String, String> environment,
  }) async {
    try {
      final repoDir = Directory(
        p.join(cacheRoot.path, 'repos', repoCacheKey(repo)),
      );
      await repoDir.create(recursive: true);
      final gitUrl = 'https://github.com/${repo.owner}/${repo.repo}.git';

      final dotGit = Directory(p.join(repoDir.path, '.git'));
      if (!dotGit.existsSync()) {
        final init = await _runProcess('git', const ['init'], workingDirectory: repoDir.path);
        if (init.exitCode != 0) return null;
        final addRemote = await _runProcess(
          'git',
          ['remote', 'add', 'origin', gitUrl],
          workingDirectory: repoDir.path,
        );
        if (addRemote.exitCode != 0) return null;
      } else {
        await _runProcess(
          'git',
          ['remote', 'set-url', 'origin', gitUrl],
          workingDirectory: repoDir.path,
        );
      }

      _checkCancelled();

      // Skip network fetch completely if the target commit is already local.
      final hasCommit = await _runProcess(
        'git',
        ['cat-file', '-e', '$commitSha^{commit}'],
        workingDirectory: repoDir.path,
      );
      if (hasCommit.exitCode != 0) {
        var fetched = false;
        // GitHub accepts exact full 40-char SHA shallow fetches (only KB delta).
        if (commitSha.length == 40) {
          try {
            await _runBuildCommand(
              'git',
              [
                '-c',
                'credential.helper=',
                '-c',
                'core.askPass=',
                'fetch',
                '--depth=1',
                '--no-tags',
                'origin',
                commitSha,
              ],
              workingDirectory: repoDir.path,
              environment: environment,
            );
            fetched = true;
          } catch (_) {
            if (_cancelled) rethrow;
            fetched = false;
          }
        }
        if (!fetched) {
          await _runBuildCommand(
            'git',
            [
              '-c',
              'credential.helper=',
              '-c',
              'core.askPass=',
              'fetch',
              '--depth=50',
              '--no-tags',
              'origin',
              repo.branch,
            ],
            workingDirectory: repoDir.path,
            environment: environment,
          );
        }
      }

      _checkCancelled();

      // Verify commit resolves and force-checkout while preserving untracked
      // build outputs (build/, macos/Pods/, .dart_tool/, rust/target/).
      final verify = await _runProcess(
        'git',
        ['rev-parse', '--verify', '$commitSha^{commit}'],
        workingDirectory: repoDir.path,
      );
      if (verify.exitCode != 0) return null;

      await _runBuildCommand(
        'git',
        ['checkout', '--force', '--detach', commitSha],
        workingDirectory: repoDir.path,
        environment: environment,
      );

      if (!File(p.join(repoDir.path, 'pubspec.yaml')).existsSync()) {
        return null;
      }
      return repoDir;
    } on SourceUpdateCancelledException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureDependencies({
    required String flutter,
    required Directory projectDir,
    required Map<String, String> environment,
    required bool allowSkipIfUnchanged,
  }) async {
    final fingerprintFile = File(
      p.join(projectDir.path, '.dart_tool', '.mangayomi_pub_fingerprint'),
    );
    final packageConfig = File(
      p.join(projectDir.path, '.dart_tool', 'package_config.json'),
    );
    final currentFingerprint = _computePubspecFingerprint(projectDir);

    if (allowSkipIfUnchanged &&
        currentFingerprint != null &&
        packageConfig.existsSync() &&
        fingerprintFile.existsSync()) {
      try {
        if (fingerprintFile.readAsStringSync().trim() == currentFingerprint) {
          return;
        }
      } catch (_) {}
    }

    if (allowSkipIfUnchanged) {
      // Try offline resolution first (~1s when packages are already cached).
      try {
        await _runBuildCommand(
          flutter,
          const ['pub', 'get', '--offline'],
          workingDirectory: projectDir.path,
          environment: environment,
        );
        _savePubspecFingerprint(fingerprintFile, currentFingerprint);
        return;
      } catch (_) {
        if (_cancelled) rethrow;
      }
    }

    await _runPubGetWithRecovery(
      flutter: flutter,
      projectDir: projectDir,
      environment: environment,
    );
    _savePubspecFingerprint(fingerprintFile, _computePubspecFingerprint(projectDir));
  }

  static String? _computePubspecFingerprint(Directory projectDir) {
    try {
      final pubspec = File(p.join(projectDir.path, 'pubspec.yaml'));
      if (!pubspec.existsSync()) return null;
      final lock = File(p.join(projectDir.path, 'pubspec.lock'));
      final pubBytes = pubspec.readAsBytesSync();
      final lockBytes = lock.existsSync() ? lock.readAsBytesSync() : const <int>[];
      return '${pubBytes.length}:${_fnv1a64Hex(pubBytes)}:${lockBytes.length}:${_fnv1a64Hex(lockBytes)}';
    } catch (_) {
      return null;
    }
  }

  /// Deterministic 64-bit FNV-1a digest (stable across process restarts, unlike
  /// Dart's randomized `String.hashCode`).
  static String _fnv1a64Hex(List<int> bytes) {
    const mask32 = 0xffffffff;
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    for (final b in bytes) {
      h1 = ((h1 ^ b) * 0x01000193) & mask32;
      h2 = ((h2 ^ (b + 17)) * 0x85ebca6b) & mask32;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static void _savePubspecFingerprint(File file, String? value) {
    if (value == null) return;
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(value);
    } catch (_) {}
  }

  /// Extracts the semantic version (without `+build`) from a `pubspec.yaml`.
  static String? readPubspecVersion(File pubspecFile) {
    try {
      if (!pubspecFile.existsSync()) return null;
      for (final line in pubspecFile.readAsLinesSync()) {
        final match = RegExp(
          r'^\s*version\s*:\s*([^\s#]+)',
        ).firstMatch(line);
        if (match != null) {
          return match.group(1)!.trim().split('+').first;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Removes the top-level `dev_dependencies:` block from [pubspecContent].
  ///
  /// Release builds (`flutter build --release`) only need runtime
  /// `dependencies`, whereas older commits often carry `dev_dependencies`
  /// (such as code generators or `flutter_test`) that conflict with newer
  /// Flutter/Dart SDKs.
  static String stripDevDependencies(String pubspecContent) {
    final lines = const LineSplitter().convert(pubspecContent);
    final out = <String>[];
    var skipping = false;
    for (final line in lines) {
      if (RegExp(r'^dev_dependencies\s*:').hasMatch(line)) {
        skipping = true;
        continue;
      }
      if (skipping && RegExp(r'^[A-Za-z0-9_-]+\s*:').hasMatch(line)) {
        skipping = false;
      }
      if (!skipping) {
        out.add(line);
      }
    }
    final trailingNewline = pubspecContent.endsWith('\n') ? '\n' : '';
    return '${out.join('\n')}$trailingNewline';
  }

  /// Parses `git:` dependency entries from `dependencies:` and
  /// `dependency_overrides:` in [pubspecContent].
  static List<PubGitDependency> extractGitDependencies(String pubspecContent) {
    final lines = const LineSplitter().convert(pubspecContent);
    final results = <PubGitDependency>[];
    String? currentSection;
    String? currentPkg;
    var inGitBlock = false;
    String? gitUrl;
    String? subPath;

    void flush() {
      if (currentPkg != null && gitUrl != null && gitUrl!.isNotEmpty) {
        final repoName = _repoNameFromGitUrl(gitUrl!);
        if (repoName != null) {
          results.add(
            PubGitDependency(
              packageName: currentPkg!,
              gitUrl: gitUrl!,
              repoName: repoName,
              subPath: subPath,
            ),
          );
        }
      }
      currentPkg = null;
      inGitBlock = false;
      gitUrl = null;
      subPath = null;
    }

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;

      final topLevel = RegExp(r'^([A-Za-z0-9_-]+)\s*:').firstMatch(line);
      if (topLevel != null) {
        flush();
        final section = topLevel.group(1)!;
        currentSection =
            (section == 'dependencies' || section == 'dependency_overrides')
            ? section
            : null;
        continue;
      }
      if (currentSection == null) continue;

      final pkgMatch = RegExp(r'^  ([A-Za-z0-9_]+)\s*:\s*(.*)$').firstMatch(line);
      if (pkgMatch != null) {
        flush();
        currentPkg = pkgMatch.group(1)!;
        continue;
      }
      if (currentPkg == null) continue;

      final gitInline = RegExp(r'^    git\s*:\s*(\S+)').firstMatch(line);
      if (gitInline != null) {
        gitUrl = _unquoteYaml(gitInline.group(1)!);
        inGitBlock = false;
        continue;
      }
      if (RegExp(r'^    git\s*:\s*$').hasMatch(line)) {
        inGitBlock = true;
        continue;
      }
      if (inGitBlock) {
        final urlMatch = RegExp(r'^      url\s*:\s*(\S+)').firstMatch(line);
        if (urlMatch != null) {
          gitUrl = _unquoteYaml(urlMatch.group(1)!);
          continue;
        }
        final pathMatch = RegExp(r'^      path\s*:\s*(.+)$').firstMatch(line);
        if (pathMatch != null) {
          subPath = _unquoteYaml(pathMatch.group(1)!.trim());
          continue;
        }
        if (!line.startsWith('      ')) {
          inGitBlock = false;
        }
      }
    }
    flush();
    return results;
  }

  /// Runtime packages tightly coupled to checked-in generated files (`*.g.dart`,
  /// `*.freezed.dart`) whose versions should stay pinned to `pubspec.lock` when
  /// `dev_dependencies` are stripped for a release build.
  static const List<String> _codegenCoupledPackages = [
    'riverpod',
    'flutter_riverpod',
    'riverpod_annotation',
    'isar_community',
    'isar_community_flutter_libs',
    'freezed_annotation',
  ];

  /// Extracts `packageName -> version` for all hosted packages from a
  /// `pubspec.lock` file.
  static Map<String, String> extractLockedHostedVersions(
    String pubspecLockContent,
  ) {
    final lines = const LineSplitter().convert(pubspecLockContent);
    final result = <String, String>{};
    String? currentPkg;
    String? currentSource;
    String? currentVersion;

    void flush() {
      if (currentPkg != null &&
          currentSource == 'hosted' &&
          currentVersion != null &&
          currentVersion!.isNotEmpty) {
        result[currentPkg!] = currentVersion!;
      }
      currentPkg = null;
      currentSource = null;
      currentVersion = null;
    }

    for (final line in lines) {
      final pkgMatch = RegExp(r'^  ([A-Za-z0-9_]+):\s*$').firstMatch(line);
      if (pkgMatch != null) {
        flush();
        currentPkg = pkgMatch.group(1)!;
        continue;
      }
      if (currentPkg == null) continue;
      final sourceMatch = RegExp(r'^    source:\s*(\S+)').firstMatch(line);
      if (sourceMatch != null) {
        currentSource = _unquoteYaml(sourceMatch.group(1)!);
        continue;
      }
      final versionMatch = RegExp(r'^    version:\s*(.+)$').firstMatch(line);
      if (versionMatch != null) {
        currentVersion = _unquoteYaml(versionMatch.group(1)!);
        continue;
      }
    }
    flush();
    return result;
  }

  /// Merges [versionOverrides] (`packageName -> exactVersion`) into the
  /// top-level `dependency_overrides:` section of [pubspecContent], preserving
  /// all other existing overrides.
  static String mergeVersionOverrides(
    String pubspecContent,
    Map<String, String> versionOverrides,
  ) {
    if (versionOverrides.isEmpty) return pubspecContent;
    final lines = const LineSplitter().convert(pubspecContent);
    final out = <String>[];
    var inOverrides = false;
    var skippingExistingPkg = false;
    var inserted = false;

    void emitOverrides() {
      for (final entry in versionOverrides.entries) {
        final escaped = entry.value.replaceAll("'", "''");
        out.add("  ${entry.key}: '$escaped'");
      }
      inserted = true;
    }

    for (final line in lines) {
      final topLevel = RegExp(r'^([A-Za-z0-9_-]+)\s*:').firstMatch(line);
      if (topLevel != null) {
        if (inOverrides && !inserted) {
          emitOverrides();
        }
        skippingExistingPkg = false;
        inOverrides = topLevel.group(1) == 'dependency_overrides';
        out.add(line);
        continue;
      }

      if (inOverrides) {
        final pkgMatch = RegExp(r'^  ([A-Za-z0-9_]+)\s*:').firstMatch(line);
        if (pkgMatch != null) {
          skippingExistingPkg = versionOverrides.containsKey(
            pkgMatch.group(1)!,
          );
          if (skippingExistingPkg) continue;
        } else if (skippingExistingPkg) {
          continue;
        }
      }
      out.add(line);
    }

    if (inOverrides && !inserted) {
      emitOverrides();
    } else if (!inserted) {
      if (out.isNotEmpty && out.last.trim().isNotEmpty) {
        out.add('');
      }
      out.add('dependency_overrides:');
      emitOverrides();
    }

    final trailingNewline = pubspecContent.endsWith('\n') ? '\n' : '';
    return '${out.join('\n')}$trailingNewline';
  }

  /// Merges [pathOverrides] (`packageName -> localPath`) into the top-level
  /// `dependency_overrides:` section of [pubspecContent], preserving all other
  /// existing overrides.
  static String mergeDependencyOverrides(
    String pubspecContent,
    Map<String, String> pathOverrides,
  ) {
    if (pathOverrides.isEmpty) return pubspecContent;
    final lines = const LineSplitter().convert(pubspecContent);
    final out = <String>[];
    var inOverrides = false;
    var skippingExistingPkg = false;
    var inserted = false;

    void emitOverrides() {
      for (final entry in pathOverrides.entries) {
        final escaped = entry.value.replaceAll("'", "''");
        out.add('  ${entry.key}:');
        out.add("    path: '$escaped'");
      }
      inserted = true;
    }

    for (final line in lines) {
      final topLevel = RegExp(r'^([A-Za-z0-9_-]+)\s*:').firstMatch(line);
      if (topLevel != null) {
        if (inOverrides && !inserted) {
          emitOverrides();
        }
        skippingExistingPkg = false;
        inOverrides = topLevel.group(1) == 'dependency_overrides';
        out.add(line);
        continue;
      }

      if (inOverrides) {
        final pkgMatch = RegExp(r'^  ([A-Za-z0-9_]+)\s*:').firstMatch(line);
        if (pkgMatch != null) {
          skippingExistingPkg = pathOverrides.containsKey(pkgMatch.group(1)!);
          if (skippingExistingPkg) continue;
        } else if (skippingExistingPkg) {
          continue;
        }
      }
      out.add(line);
    }

    if (inOverrides && !inserted) {
      emitOverrides();
    } else if (!inserted) {
      if (out.isNotEmpty && out.last.trim().isNotEmpty) {
        out.add('');
      }
      out.add('dependency_overrides:');
      emitOverrides();
    }

    final trailingNewline = pubspecContent.endsWith('\n') ? '\n' : '';
    return '${out.join('\n')}$trailingNewline';
  }

  /// Finds the local pub-cache directory (`PUB_CACHE` or default platform path).
  static Directory? resolvePubCacheDir({
    Map<String, String>? environment,
    bool? isWindows,
  }) {
    final env = environment ?? Platform.environment;
    final win = isWindows ?? Platform.isWindows;
    final explicit = (env['PUB_CACHE'] ?? '').trim();
    if (explicit.isNotEmpty) return Directory(explicit);
    if (win) {
      final localAppData = (env['LOCALAPPDATA'] ?? env['APPDATA'] ?? '').trim();
      if (localAppData.isEmpty) return null;
      return Directory(p.join(localAppData, 'Pub', 'Cache'));
    }
    final home = (env['HOME'] ?? '').trim();
    if (home.isEmpty) return null;
    return Directory(p.join(home, '.pub-cache'));
  }

  /// Looks up a previously cached git checkout for [repoName] (plus optional
  /// [subPath]) inside `<pub-cache>/git/`.
  static Directory? findCachedPubGitCheckout({
    required String repoName,
    String? subPath,
    Directory? pubCacheDir,
    Map<String, String>? environment,
    bool? isWindows,
  }) {
    final cacheRoot =
        pubCacheDir ??
        resolvePubCacheDir(environment: environment, isWindows: isWindows);
    if (cacheRoot == null) return null;
    final gitRoot = Directory(p.join(cacheRoot.path, 'git'));
    if (!gitRoot.existsSync()) return null;

    final prefix = '${repoName.toLowerCase()}-';
    final matches = <Directory>[];
    for (final entity in gitRoot.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final base = p.basename(entity.path).toLowerCase();
      if (base == 'cache' || !base.startsWith(prefix)) continue;
      final target = (subPath != null && subPath.isNotEmpty)
          ? Directory(p.join(entity.path, subPath))
          : entity;
      if (File(p.join(target.path, 'pubspec.yaml')).existsSync()) {
        matches.add(target);
      }
    }
    if (matches.isEmpty) return null;
    matches.sort((a, b) {
      final aMod = a.statSync().modified;
      final bMod = b.statSync().modified;
      return bMod.compareTo(aMod);
    });
    return matches.first;
  }

  Future<void> _runPubGetWithRecovery({
    required String flutter,
    required Directory projectDir,
    required Map<String, String> environment,
  }) async {
    final pubspecFile = File(p.join(projectDir.path, 'pubspec.yaml'));
    final lockFile = File(p.join(projectDir.path, 'pubspec.lock'));
    try {
      await _runBuildCommand(
        flutter,
        const ['pub', 'get'],
        workingDirectory: projectDir.path,
        environment: environment,
      );
      return;
    } catch (firstError) {
      if (_cancelled || !pubspecFile.existsSync()) rethrow;

      // Retry 1: Strip dev_dependencies (never used by release builds, and
      // older commits frequently conflict with newer Flutter SDK test_api),
      // while pinning codegen-coupled runtime packages (e.g. riverpod) to their
      // pubspec.lock versions so checked-in *.g.dart files stay compatible.
      final original = await pubspecFile.readAsString();
      var patched = stripDevDependencies(original);
      var changed = patched != original;

      final lockedCodegen = _extractCodegenVersionPins(lockFile);
      if (lockedCodegen.isNotEmpty) {
        patched = mergeVersionOverrides(patched, lockedCodegen);
        changed = true;
      }

      // If the initial failure already points to an unreachable git repo, apply
      // cached local git overrides right away.
      final initialOverrides = await _resolveUnreachableGitOverrides(
        patched,
        errorText: '$firstError',
        environment: environment,
      );
      if (initialOverrides.isNotEmpty) {
        patched = mergeDependencyOverrides(patched, initialOverrides);
        changed = true;
      }

      if (!changed) rethrow;
      await pubspecFile.writeAsString(patched);
      _checkCancelled();

      try {
        await _runBuildCommand(
          flutter,
          const ['pub', 'get'],
          workingDirectory: projectDir.path,
          environment: environment,
        );
        return;
      } catch (secondError) {
        if (_cancelled) rethrow;

        // Retry 2: After stripping dev_dependencies, pub may now attempt to
        // fetch a dead git dependency (e.g. removed GitHub repo) that already
        // exists in the user's local pub cache.
        final fallbackOverrides = await _resolveUnreachableGitOverrides(
          patched,
          errorText: '$secondError',
          environment: environment,
          probeAllGitDeps: true,
        );
        if (fallbackOverrides.isEmpty) rethrow;

        final withOverrides = mergeDependencyOverrides(
          patched,
          fallbackOverrides,
        );
        if (withOverrides == patched) rethrow;
        await pubspecFile.writeAsString(withOverrides);
        _checkCancelled();

        await _runBuildCommand(
          flutter,
          const ['pub', 'get'],
          workingDirectory: projectDir.path,
          environment: environment,
        );
      }
    }
  }

  Map<String, String> _extractCodegenVersionPins(File lockFile) {
    try {
      if (!lockFile.existsSync()) return const {};
      final locked = extractLockedHostedVersions(lockFile.readAsStringSync());
      return {
        for (final pkg in _codegenCoupledPackages) pkg: ?locked[pkg],
      };
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, String>> _resolveUnreachableGitOverrides(
    String pubspecContent, {
    required String errorText,
    required Map<String, String> environment,
    bool probeAllGitDeps = false,
  }) async {
    final lowerError = errorText.toLowerCase();
    final looksLikeGitFailure =
        lowerError.contains('git') ||
        lowerError.contains('repository not found') ||
        lowerError.contains('could not read username') ||
        lowerError.contains('failed to run') ||
        lowerError.contains('404');
    if (!looksLikeGitFailure && !probeAllGitDeps) return const {};

    final gitDeps = extractGitDependencies(pubspecContent);
    final overrides = <String, String>{};
    for (final dep in gitDeps) {
      final mentioned =
          lowerError.contains(dep.packageName.toLowerCase()) ||
          lowerError.contains(dep.repoName.toLowerCase()) ||
          lowerError.contains(dep.gitUrl.toLowerCase());
      var unreachable = mentioned;
      if (!unreachable && probeAllGitDeps) {
        unreachable = await _isGitRemoteUnreachable(
          dep.gitUrl,
          environment: environment,
        );
      }
      if (!unreachable) continue;

      final cached = findCachedPubGitCheckout(
        repoName: dep.repoName,
        subPath: dep.subPath,
        environment: environment,
        isWindows: _isWindows,
      );
      if (cached != null) {
        overrides[dep.packageName] = cached.path;
      }
    }
    return overrides;
  }

  Future<bool> _isGitRemoteUnreachable(
    String gitUrl, {
    required Map<String, String> environment,
  }) async {
    try {
      final result = await _runProcess('git', [
        '-c',
        'credential.helper=',
        '-c',
        'core.askPass=',
        'ls-remote',
        '--heads',
        gitUrl,
      ]);
      return result.exitCode != 0;
    } catch (_) {
      return false;
    }
  }

  static String? _repoNameFromGitUrl(String rawUrl) {
    final cleaned = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return null;
    final lastSlash = cleaned.lastIndexOf('/');
    var tail = lastSlash >= 0 ? cleaned.substring(lastSlash + 1) : cleaned;
    if (tail.endsWith('.git')) {
      tail = tail.substring(0, tail.length - 4);
    }
    return tail.isEmpty ? null : tail;
  }

  static String _unquoteYaml(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length >= 2 &&
        ((trimmed.startsWith("'") && trimmed.endsWith("'")) ||
            (trimmed.startsWith('"') && trimmed.endsWith('"')))) {
      return trimmed.substring(1, trimmed.length - 1);
    }
    return trimmed;
  }

  void _checkCancelled() {
    if (_cancelled) throw const SourceUpdateCancelledException();
  }

  Future<void> _downloadArchive({
    required Uri uri,
    required File destination,
    required void Function(int received, int total) onProgress,
  }) async {
    final httpClient = client ?? http.Client();
    if (client == null) _ownedClient = httpClient;
    try {
      final request = http.Request('GET', uri)
        ..headers['User-Agent'] = 'Mangayomi';
      final response = await httpClient.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Failed to download source archive (HTTP ${response.statusCode})',
          uri: uri,
        );
      }
      final total = response.contentLength ?? 0;
      var received = 0;
      final sink = destination.openWrite();
      try {
        await for (final chunk in response.stream) {
          if (_cancelled) {
            throw const SourceUpdateCancelledException();
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress(received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
    } finally {
      if (client == null) {
        _ownedClient?.close();
        _ownedClient = null;
      }
    }
  }

  Future<void> _runBuildCommand(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required Map<String, String> environment,
  }) async {
    final process = await _startProcess(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: _isWindows,
    );
    _activeProcess = process;
    final tailLines = <String>[];
    void capture(String chunk) {
      for (final line in const LineSplitter().convert(chunk)) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        tailLines.add(trimmed);
        if (tailLines.length > 15) {
          tailLines.removeAt(0);
        }
      }
    }

    final stdoutDone = process.stdout
        .transform(utf8.decoder)
        .listen(capture)
        .asFuture<void>();
    final stderrDone = process.stderr
        .transform(utf8.decoder)
        .listen(capture)
        .asFuture<void>();

    final exitCode = await process.exitCode;
    await Future.wait([stdoutDone, stderrDone]);
    if (identical(_activeProcess, process)) {
      _activeProcess = null;
    }
    _checkCancelled();
    if (exitCode != 0) {
      final summary = tailLines.isEmpty
          ? 'Command exited with code $exitCode'
          : tailLines.takeLast(12).join('\n');
      throw ProcessException(executable, arguments, summary, exitCode);
    }
  }

  Directory? _findProjectRoot(Directory extractDir) {
    if (File(p.join(extractDir.path, 'pubspec.yaml')).existsSync()) {
      return extractDir;
    }
    for (final entity in extractDir.listSync(followLinks: false)) {
      if (entity is Directory &&
          File(p.join(entity.path, 'pubspec.yaml')).existsSync()) {
        return entity;
      }
    }
    return null;
  }

  Directory? _findBuiltBundle(Directory projectDir) {
    if (_isMacOS) {
      final releaseDir = Directory(
        p.join(projectDir.path, 'build', 'macos', 'Build', 'Products', 'Release'),
      );
      if (!releaseDir.existsSync()) return null;
      for (final entity in releaseDir.listSync(followLinks: false)) {
        if (entity is Directory && entity.path.endsWith('.app')) {
          return entity;
        }
      }
      return null;
    }
    if (_isWindows) {
      for (final arch in const ['x64', 'arm64']) {
        final dir = Directory(
          p.join(projectDir.path, 'build', 'windows', arch, 'runner', 'Release'),
        );
        if (dir.existsSync()) return dir;
      }
      return null;
    }
    if (_isLinux) {
      for (final arch in const ['x64', 'arm64']) {
        final dir = Directory(
          p.join(projectDir.path, 'build', 'linux', arch, 'release', 'bundle'),
        );
        if (dir.existsSync()) return dir;
      }
      return null;
    }
    return null;
  }
}

extension _TailLines<T> on List<T> {
  Iterable<T> takeLast(int count) =>
      length <= count ? this : sublist(length - count);
}

/// A parsed `git:` dependency declaration from `pubspec.yaml`.
class PubGitDependency {
  const PubGitDependency({
    required this.packageName,
    required this.gitUrl,
    required this.repoName,
    this.subPath,
  });

  final String packageName;
  final String gitUrl;
  final String repoName;
  final String? subPath;
}
