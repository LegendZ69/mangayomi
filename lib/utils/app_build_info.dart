import 'dart:io';

import 'package:path/path.dart' as p;

/// Compile-time commit hash passed via `--dart-define=GIT_COMMIT=<sha>`.
const String kGitCommitDefine = String.fromEnvironment('GIT_COMMIT');

/// Compile-time branch passed via `--dart-define=GIT_BRANCH=<branch>`.
const String kGitBranchDefine = String.fromEnvironment('GIT_BRANCH');

/// Compile-time repository slug passed via `--dart-define=BUILD_REPO=<owner/repo>`.
const String kBuildRepoDefine = String.fromEnvironment('BUILD_REPO');

final RegExp _shaPattern = RegExp(r'^[0-9a-fA-F]{7,40}$');

/// Resolves the commit and branch metadata embedded at build time or read from
/// an enclosing local `.git` checkout on desktop builds.
class AppBuildInfo {
  const AppBuildInfo._();

  static bool get _isFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  /// Shortens a commit SHA to 7 characters for display.
  static String shortSha(String sha) =>
      sha.length > 7 ? sha.substring(0, 7) : sha;

  /// Resolves the build's commit SHA from `--dart-define=GIT_COMMIT` or, when
  /// running from a local git checkout on desktop, from `.git/HEAD`.
  static String? resolveLocalGitCommit({
    String? startPath,
    bool? checkGitCheckout,
  }) {
    final defined = kGitCommitDefine.trim();
    if (_shaPattern.hasMatch(defined)) return defined;

    final allowGit = checkGitCheckout ?? !_isFlutterTest;
    if (!allowGit) return null;

    final head = _readGitHead(startPath: startPath);
    if (head == null) return null;
    if (_shaPattern.hasMatch(head.content)) return head.content;
    if (!head.content.startsWith('ref: ')) return null;

    final refName = head.content.substring(5).trim();
    final refFile = File(p.join(head.gitDir.path, refName));
    if (refFile.existsSync()) {
      final sha = refFile.readAsStringSync().trim();
      if (_shaPattern.hasMatch(sha)) return sha;
    }

    final packedRefs = File(p.join(head.gitDir.path, 'packed-refs'));
    if (packedRefs.existsSync()) {
      for (final line in packedRefs.readAsLinesSync()) {
        final trimmed = line.trim();
        if (trimmed.isEmpty ||
            trimmed.startsWith('#') ||
            trimmed.startsWith('^')) {
          continue;
        }
        final parts = trimmed.split(' ');
        if (parts.length >= 2 && parts[1] == refName) {
          if (_shaPattern.hasMatch(parts[0])) return parts[0];
        }
      }
    }
    return null;
  }

  /// Resolves the build's branch from `--dart-define=GIT_BRANCH` or `.git/HEAD`.
  static String? resolveLocalGitBranch({
    String? startPath,
    bool? checkGitCheckout,
  }) {
    final defined = kGitBranchDefine.trim();
    if (defined.isNotEmpty) return defined;

    final allowGit = checkGitCheckout ?? !_isFlutterTest;
    if (!allowGit) return null;

    final head = _readGitHead(startPath: startPath);
    if (head == null) return null;
    const prefix = 'ref: refs/heads/';
    if (head.content.startsWith(prefix)) {
      final branch = head.content.substring(prefix.length).trim();
      if (branch.isNotEmpty) return branch;
    }
    return null;
  }

  /// Resolves the build's repository slug from `--dart-define=BUILD_REPO`.
  static String? resolveBuildRepo() {
    final defined = kBuildRepoDefine.trim();
    return defined.isEmpty ? null : defined;
  }

  /// Resolves the effective commit SHA for the running app version, preferring:
  /// 1. Compile-time `GIT_COMMIT`
  /// 2. Persisted [settingsCommitSha] when [settingsCommitVersion] == [appVersion]
  /// 3. Local `.git/HEAD` when running inside a git checkout.
  static String? effectiveInstalledCommit({
    required String appVersion,
    String? settingsCommitSha,
    String? settingsCommitVersion,
    String? startPath,
    bool? checkGitCheckout,
  }) {
    final defined = kGitCommitDefine.trim();
    if (_shaPattern.hasMatch(defined)) return defined;

    final stored = settingsCommitSha?.trim() ?? '';
    if (stored.isNotEmpty &&
        settingsCommitVersion == appVersion &&
        _shaPattern.hasMatch(stored)) {
      return stored;
    }

    return resolveLocalGitCommit(
      startPath: startPath,
      checkGitCheckout: checkGitCheckout,
    );
  }

  static String? normalizeSha(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return _shaPattern.hasMatch(trimmed) ? trimmed : null;
  }

  static _GitHead? _readGitHead({String? startPath}) {
    final candidates = <String>[
      ?startPath,
      if (startPath == null) ...[
        File(Platform.resolvedExecutable).parent.path,
        Directory.current.path,
      ],
    ];
    for (final candidate in candidates) {
      final gitDir = _findGitDir(candidate);
      if (gitDir == null) continue;
      final headFile = File(p.join(gitDir.path, 'HEAD'));
      if (!headFile.existsSync()) continue;
      try {
        return _GitHead(gitDir, headFile.readAsStringSync().trim());
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static Directory? _findGitDir(String startDir) {
    try {
      var current = Directory(startDir).absolute;
      for (var i = 0; i < 16; i++) {
        final dotGitDir = Directory(p.join(current.path, '.git'));
        if (dotGitDir.existsSync()) return dotGitDir;
        final dotGitFile = File(p.join(current.path, '.git'));
        if (dotGitFile.existsSync()) {
          final text = dotGitFile.readAsStringSync().trim();
          const marker = 'gitdir:';
          if (text.startsWith(marker)) {
            final target = text.substring(marker.length).trim();
            final resolved = p.isAbsolute(target)
                ? target
                : p.normalize(p.join(current.path, target));
            final dir = Directory(resolved);
            if (dir.existsSync()) return dir;
          }
        }
        final parent = current.parent;
        if (parent.path == current.path) break;
        current = parent;
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}

class _GitHead {
  const _GitHead(this.gitDir, this.content);

  final Directory gitDir;
  final String content;
}
