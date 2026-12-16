import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/utils/app_build_info.dart';

/// How the app checks for updates.
enum AppUpdateChannel {
  releases,
  preReleases,
  latestCommit;

  static AppUpdateChannel fromIndex(int? index) {
    if (index == null || index < 0 || index >= AppUpdateChannel.values.length) {
      return AppUpdateChannel.releases;
    }
    return AppUpdateChannel.values[index];
  }
}

/// Built-in GitHub repository presets offered in About settings.
class UpdateRepoPreset {
  const UpdateRepoPreset({
    required this.slug,
    required this.defaultBranch,
    this.isOfficial = false,
  });

  final String slug;
  final String defaultBranch;
  final bool isOfficial;

  /// Legacy upstream repository removed from GitHub (returns HTTP 404).
  static const String retiredUpstreamSlug = 'kodjodevf/mangayomi';

  static const official = UpdateRepoPreset(
    slug: 'yxxyun/mangayomi',
    defaultBranch: 'main',
    isOfficial: true,
  );

  static const fork = UpdateRepoPreset(
    slug: 'LegendZ69/mangayomi',
    defaultBranch: 'better-mangayomi',
  );

  static const defaultRepo = official;

  static const presets = [official, fork];

  /// Returns built-in presets, prepending `--dart-define=BUILD_REPO` when set
  /// to a distinct valid non-retired repository.
  static List<UpdateRepoPreset> effectivePresets({String? buildRepoOverride}) {
    final buildSpec = GitHubRepoSpec.tryParse(
      buildRepoOverride ?? AppBuildInfo.resolveBuildRepo() ?? '',
    );
    if (buildSpec == null || GitHubRepoSpec.isRetiredSlug(buildSpec.slug)) {
      return presets;
    }
    final alreadyListed = presets.any(
      (p) => p.slug.toLowerCase() == buildSpec.slug.toLowerCase(),
    );
    if (alreadyListed) return presets;
    return [
      UpdateRepoPreset(
        slug: buildSpec.slug,
        defaultBranch: buildSpec.branch,
        isOfficial: true,
      ),
      ...presets,
    ];
  }
}

/// Validated `owner/repo` + `branch` specification for GitHub API queries.
class GitHubRepoSpec {
  const GitHubRepoSpec({
    required this.owner,
    required this.repo,
    this.branch = 'main',
  });

  final String owner;
  final String repo;
  final String branch;

  String get slug => '$owner/$repo';

  String get htmlUrl => 'https://github.com/$owner/$repo';

  String branchUrl([String? customBranch]) =>
      '$htmlUrl/tree/${Uri.encodeComponent(customBranch ?? branch)}';

  /// Public GitHub source archive URL (does not consume REST API rate limit).
  Uri sourceArchiveUri(String ref, {bool zip = false}) => Uri.https(
    'codeload.github.com',
    '/$owner/$repo/${zip ? 'zip' : 'tar.gz'}/${Uri.encodeComponent(ref)}',
  );

  static final RegExp _segmentPattern = RegExp(r'^[A-Za-z0-9_.-]+$');
  static final RegExp _branchPattern = RegExp(r'^[A-Za-z0-9_./-]+$');

  /// Parses `owner/repo` or a `https://github.com/owner/repo` URL, returning
  /// `null` when invalid.
  static GitHubRepoSpec? tryParse(String raw, {String? branch}) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null || uri.host.toLowerCase() != 'github.com') return null;
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.length < 2) return null;
      trimmed = '${segments[0]}/${segments[1]}';
    }

    if (trimmed.endsWith('.git')) {
      trimmed = trimmed.substring(0, trimmed.length - 4);
    }
    trimmed = trimmed.replaceAll(RegExp(r'^/+|/+$'), '');

    final parts = trimmed.split('/');
    if (parts.length != 2) return null;
    final owner = parts[0].trim();
    final repo = parts[1].trim();
    if (!_segmentPattern.hasMatch(owner) || !_segmentPattern.hasMatch(repo)) {
      return null;
    }

    final cleanBranch = (branch ?? 'main').trim();
    final effectiveBranch =
        cleanBranch.isNotEmpty && isValidBranch(cleanBranch)
        ? cleanBranch
        : 'main';

    return GitHubRepoSpec(owner: owner, repo: repo, branch: effectiveBranch);
  }

  /// Returns `true` when [rawSlug] refers to the retired upstream repository
  /// that is no longer available on GitHub.
  static bool isRetiredSlug(String? rawSlug) {
    final parsed = tryParse(rawSlug ?? '');
    if (parsed == null) return false;
    return parsed.slug.toLowerCase() ==
        UpdateRepoPreset.retiredUpstreamSlug.toLowerCase();
  }

  /// Resolves the default repository for this build, honoring
  /// `--dart-define=BUILD_REPO` when valid and active, otherwise falling back
  /// to [UpdateRepoPreset.defaultRepo].
  static GitHubRepoSpec defaultSpec({
    String? branch,
    String? buildRepoOverride,
  }) {
    final fromDefine = tryParse(
      buildRepoOverride ?? AppBuildInfo.resolveBuildRepo() ?? '',
      branch: branch,
    );
    if (fromDefine != null && !isRetiredSlug(fromDefine.slug)) {
      return fromDefine;
    }
    final cleanBranch = (branch ?? UpdateRepoPreset.defaultRepo.defaultBranch)
        .trim();
    final effectiveBranch =
        cleanBranch.isNotEmpty && isValidBranch(cleanBranch)
        ? cleanBranch
        : UpdateRepoPreset.defaultRepo.defaultBranch;
    return tryParse(
      UpdateRepoPreset.defaultRepo.slug,
      branch: effectiveBranch,
    )!;
  }

  /// Parses [rawSlug] + [branch], falling back to [defaultSpec] when unset or
  /// malformed.
  static GitHubRepoSpec resolve(
    String? rawSlug, {
    String? branch,
    String? buildRepoOverride,
  }) {
    return tryParse(rawSlug ?? '', branch: branch) ??
        defaultSpec(branch: branch, buildRepoOverride: buildRepoOverride);
  }

  /// Resolves a persisted repository setting, transparently migrating unset,
  /// malformed, or retired upstream (`kodjodevf/mangayomi`) values to
  /// [defaultSpec].
  static GitHubRepoSpec resolveConfigured(
    String? rawSlug, {
    String? branch,
    String? buildRepoOverride,
  }) {
    if (isRetiredSlug(rawSlug)) {
      return defaultSpec(branch: branch, buildRepoOverride: buildRepoOverride);
    }
    return resolve(
      rawSlug,
      branch: branch,
      buildRepoOverride: buildRepoOverride,
    );
  }

  /// Returns `true` when [rawBranch] is a safe branch name.
  static bool isValidBranch(String rawBranch) {
    final trimmed = rawBranch.trim();
    return trimmed.isNotEmpty &&
        !trimmed.contains('..') &&
        _branchPattern.hasMatch(trimmed);
  }

  @override
  bool operator ==(Object other) =>
      other is GitHubRepoSpec &&
      other.owner.toLowerCase() == owner.toLowerCase() &&
      other.repo.toLowerCase() == repo.toLowerCase() &&
      other.branch == branch;

  @override
  int get hashCode =>
      Object.hash(owner.toLowerCase(), repo.toLowerCase(), branch);
}

/// Error returned by the GitHub REST API (rate limits, missing repo/branch, etc.).
class GitHubApiException extends HttpException {
  GitHubApiException(
    super.message, {
    required this.statusCode,
    super.uri,
    this.isRateLimited = false,
    this.rateLimitResetAt,
    this.apiMessage,
  });

  final int statusCode;
  final bool isRateLimited;
  final DateTime? rateLimitResetAt;
  final String? apiMessage;

  /// Whether GitHub reported that the target repository, branch, or commit
  /// does not exist (404 Not Found or 422 Unprocessable Entity).
  bool get isNotFound => statusCode == 404 || statusCode == 422;

  /// Whether GitHub specifically reported that the requested branch or commit
  /// ref was not found on an otherwise existing repository.
  bool get isBranchOrCommitNotFound =>
      statusCode == 422 ||
      (statusCode == 404 &&
          (apiMessage?.toLowerCase().contains('no commit found') ?? false));
}

/// A file of a release, and its size in bytes.
class UpdateAsset {
  final String url;
  final int size;
  final String name;

  const UpdateAsset(this.url, {this.size = 0, this.name = ''});

  /// Asset file name, preferring GitHub's explicit `name` when available.
  String get fileName {
    if (name.isNotEmpty) return name;
    final uri = Uri.tryParse(url);
    final last = uri?.pathSegments.lastOrNull;
    if (last != null && last.isNotEmpty) return last;
    return url.split('/').lastOrNull ?? '';
  }

  @override
  bool operator ==(Object other) =>
      other is UpdateAsset &&
      other.url == url &&
      other.size == size &&
      other.name == name;

  @override
  int get hashCode => Object.hash(url, size, name);
}

/// A single Git commit fetched from GitHub.
class CommitInfo {
  const CommitInfo({
    required this.sha,
    required this.message,
    required this.authorName,
    this.authorLogin,
    this.date,
    required this.url,
  });

  final String sha;
  final String message;
  final String authorName;
  final String? authorLogin;
  final DateTime? date;
  final String url;

  String get shortSha => AppBuildInfo.shortSha(sha);

  String get _normalizedMessage => message.replaceAll(r'\n', '\n');

  String get title => _normalizedMessage.split('\n').first.trim();

  String get body {
    final normalized = _normalizedMessage;
    final newline = normalized.indexOf('\n');
    return newline < 0 ? '' : normalized.substring(newline + 1).trim();
  }
}

/// Result of comparing a baseline commit/tag against the branch head.
class CommitComparison {
  const CommitComparison({
    required this.baseSha,
    required this.headSha,
    required this.aheadBy,
    this.behindBy = 0,
    required this.status,
    required this.compareUrl,
    this.commits = const [],
    this.workflowRunUrl,
  });

  final String baseSha;
  final String headSha;
  final int aheadBy;
  final int behindBy;
  final String status;
  final String compareUrl;
  final List<CommitInfo> commits;
  final String? workflowRunUrl;

  bool get hasNewerCommits =>
      aheadBy > 0 || (status == 'diverged' && commits.isNotEmpty);
}

/// A release (or newer commit) offered as an update or shown in version history.
class UpdateInfo {
  final String version;
  final String notes;
  final String pageUrl;
  final List<UpdateAsset> assets;
  final DateTime? publishedAt;
  final bool prerelease;
  final String? tagName;
  final String? commitSha;
  final String? currentCommitSha;
  final String? repository;
  final String? branch;
  final int? commitsAhead;
  final List<CommitInfo> commits;
  final String? compareUrl;
  final String? workflowRunUrl;
  final bool isCommitUpdate;
  final UpdateInfo? latestRelease;

  const UpdateInfo({
    required this.version,
    required this.notes,
    required this.pageUrl,
    this.assets = const [],
    this.publishedAt,
    this.prerelease = false,
    this.tagName,
    this.commitSha,
    this.currentCommitSha,
    this.repository,
    this.branch,
    this.commitsAhead,
    this.commits = const [],
    this.compareUrl,
    this.workflowRunUrl,
    this.isCommitUpdate = false,
    this.latestRelease,
  });

  bool get isPreRelease => prerelease || version.contains('-');

  UpdateInfo copyWith({
    String? version,
    String? notes,
    String? pageUrl,
    List<UpdateAsset>? assets,
    DateTime? publishedAt,
    bool? prerelease,
    String? tagName,
    String? commitSha,
    String? currentCommitSha,
    String? repository,
    String? branch,
    int? commitsAhead,
    List<CommitInfo>? commits,
    String? compareUrl,
    String? workflowRunUrl,
    bool? isCommitUpdate,
    UpdateInfo? latestRelease,
  }) {
    return UpdateInfo(
      version: version ?? this.version,
      notes: notes ?? this.notes,
      pageUrl: pageUrl ?? this.pageUrl,
      assets: assets ?? this.assets,
      publishedAt: publishedAt ?? this.publishedAt,
      prerelease: prerelease ?? this.prerelease,
      tagName: tagName ?? this.tagName,
      commitSha: commitSha ?? this.commitSha,
      currentCommitSha: currentCommitSha ?? this.currentCommitSha,
      repository: repository ?? this.repository,
      branch: branch ?? this.branch,
      commitsAhead: commitsAhead ?? this.commitsAhead,
      commits: commits ?? this.commits,
      compareUrl: compareUrl ?? this.compareUrl,
      workflowRunUrl: workflowRunUrl ?? this.workflowRunUrl,
      isCommitUpdate: isCommitUpdate ?? this.isCommitUpdate,
      latestRelease: latestRelease ?? this.latestRelease,
    );
  }
}

/// Client for GitHub Releases, Commits, Comparisons, and Workflow Runs.
class GitHubUpdateService {
  const GitHubUpdateService._();

  static const Map<String, String> _headers = {
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'Mangayomi',
  };

  static http.Client _resolveClient(http.Client? client) =>
      client ?? MClient.init(reqcopyWith: {'useDartHttpClient': true});

  static void _ensureSuccess(http.Response res, Uri uri) {
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    String? apiMessage;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        apiMessage = decoded['message'] as String?;
      }
    } catch (_) {
      // Non-JSON error body.
    }
    final remaining = int.tryParse(res.headers['x-ratelimit-remaining'] ?? '');
    final resetEpoch = int.tryParse(res.headers['x-ratelimit-reset'] ?? '');
    final rateLimited =
        res.statusCode == 429 ||
        (res.statusCode == 403 &&
            (remaining == 0 ||
                (apiMessage?.toLowerCase().contains('rate limit') ?? false)));
    throw GitHubApiException(
      'GitHub API request failed (${res.statusCode})'
      '${apiMessage != null ? ': $apiMessage' : ''}',
      statusCode: res.statusCode,
      uri: uri,
      isRateLimited: rateLimited,
      rateLimitResetAt: resetEpoch != null
          ? DateTime.fromMillisecondsSinceEpoch(resetEpoch * 1000).toLocal()
          : null,
      apiMessage: apiMessage,
    );
  }

  /// Parses a single GitHub release JSON object into [UpdateInfo]. Returns
  /// `null` for drafts or releases with empty tags.
  static UpdateInfo? parseRelease(
    Map<String, dynamic> release, {
    String? repository,
  }) {
    if (release['draft'] as bool? ?? false) return null;
    final tagName =
        (release['tag_name'] as String?) ?? (release['name'] as String?) ?? '';
    final cleanVersion = tagName
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first;
    if (cleanVersion.isEmpty) return null;

    final body = (release['body'] as String?) ?? '';
    final htmlUrl = (release['html_url'] as String?) ?? '';
    final prerelease = release['prerelease'] as bool? ?? false;
    final targetCommitish = release['target_commitish'] as String?;
    final commitSha =
        AppBuildInfo.normalizeSha(targetCommitish) ??
        _extractCommitShaFromReleaseBody(body);
    final rawAssets = release['assets'] as List<dynamic>? ?? const [];
    final assets = <UpdateAsset>[
      for (final asset in rawAssets.whereType<Map<String, dynamic>>())
        if (asset['browser_download_url'] case final Object url)
          UpdateAsset(
            '$url',
            size: (asset['size'] as num?)?.toInt() ?? 0,
            name: (asset['name'] as String?) ?? '',
          ),
    ];

    return UpdateInfo(
      version: cleanVersion,
      notes: body,
      pageUrl: htmlUrl,
      assets: assets,
      publishedAt: DateTime.tryParse(
        (release['published_at'] as String?) ?? '',
      )?.toLocal(),
      prerelease: prerelease,
      tagName: tagName.trim(),
      commitSha: commitSha,
      repository: repository,
    );
  }

  static final RegExp _bodyCommitPattern = RegExp(
    r'(?:<!--\s*commit\s*:\s*|(?:^|\n)\s*commit\s*:\s*)([0-9a-fA-F]{7,40})\b',
    caseSensitive: false,
  );

  static String? _extractCommitShaFromReleaseBody(String body) {
    final match = _bodyCommitPattern.firstMatch(body);
    if (match == null) return null;
    return AppBuildInfo.normalizeSha(match.group(1));
  }

  /// Parses a single GitHub commit JSON object into [CommitInfo].
  static CommitInfo? parseCommit(Map<String, dynamic> json) {
    final sha = (json['sha'] as String?)?.trim() ?? '';
    if (sha.isEmpty) return null;
    final commit = json['commit'] as Map<String, dynamic>? ?? const {};
    final authorMeta = commit['author'] as Map<String, dynamic>? ?? const {};
    final githubAuthor = json['author'] as Map<String, dynamic>?;
    final message = (commit['message'] as String?) ?? '';
    final authorName =
        (authorMeta['name'] as String?) ??
        (githubAuthor?['login'] as String?) ??
        'Unknown';
    final dateStr = authorMeta['date'] as String?;
    return CommitInfo(
      sha: sha,
      message: message,
      authorName: authorName,
      authorLogin: githubAuthor?['login'] as String?,
      date: dateStr != null ? DateTime.tryParse(dateStr)?.toLocal() : null,
      url: (json['html_url'] as String?) ?? '',
    );
  }

  /// Fetches the latest release (optionally including pre-releases). Returns
  /// `null` if the repository has no matching release yet (HTTP 404 or empty).
  static Future<UpdateInfo?> fetchLatestRelease(
    GitHubRepoSpec repo, {
    bool includePreReleases = false,
    http.Client? client,
  }) async {
    final httpClient = _resolveClient(client);
    if (!includePreReleases) {
      final uri = Uri.https(
        'api.github.com',
        '/repos/${repo.owner}/${repo.repo}/releases/latest',
      );
      final res = await httpClient.get(uri, headers: _headers);
      if (res.statusCode == 404) return null;
      _ensureSuccess(res, uri);
      final release = jsonDecode(res.body) as Map<String, dynamic>;
      return parseRelease(release, repository: repo.slug);
    }

    final releases = await fetchReleases(repo, perPage: 10, client: httpClient);
    return releases.firstOrNull;
  }

  /// Fetches published releases (newest first), excluding drafts.
  ///
  /// GitHub returns HTTP 200 with `[]` when a repository has no releases, and
  /// HTTP 404 only when the repository itself does not exist or is private.
  static Future<List<UpdateInfo>> fetchReleases(
    GitHubRepoSpec repo, {
    int perPage = 25,
    int page = 1,
    http.Client? client,
  }) async {
    final httpClient = _resolveClient(client);
    final uri = Uri.https(
      'api.github.com',
      '/repos/${repo.owner}/${repo.repo}/releases',
      {'per_page': '$perPage', 'page': '$page'},
    );
    final res = await httpClient.get(uri, headers: _headers);
    _ensureSuccess(res, uri);
    final raw = jsonDecode(res.body) as List<dynamic>;
    return [
      for (final item in raw.whereType<Map<String, dynamic>>())
        ?parseRelease(item, repository: repo.slug),
    ];
  }

  /// Fetches the latest commit on [repo.branch].
  static Future<CommitInfo> fetchLatestCommit(
    GitHubRepoSpec repo, {
    http.Client? client,
  }) async {
    final httpClient = _resolveClient(client);
    final uri = Uri.https(
      'api.github.com',
      '/repos/${repo.owner}/${repo.repo}/commits/${repo.branch}',
    );
    final res = await httpClient.get(uri, headers: _headers);
    _ensureSuccess(res, uri);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final parsed = parseCommit(json);
    if (parsed == null) {
      throw GitHubApiException(
        'Malformed commit payload from GitHub',
        statusCode: res.statusCode,
        uri: uri,
      );
    }
    return parsed;
  }

  /// Fetches recent commits on [repo.branch], newest first.
  static Future<List<CommitInfo>> fetchCommits(
    GitHubRepoSpec repo, {
    int perPage = 30,
    int page = 1,
    http.Client? client,
  }) async {
    final httpClient = _resolveClient(client);
    final uri = Uri.https(
      'api.github.com',
      '/repos/${repo.owner}/${repo.repo}/commits',
      {'sha': repo.branch, 'per_page': '$perPage', 'page': '$page'},
    );
    final res = await httpClient.get(uri, headers: _headers);
    _ensureSuccess(res, uri);
    final raw = jsonDecode(res.body) as List<dynamic>;
    return [
      for (final item in raw.whereType<Map<String, dynamic>>())
        ?parseCommit(item),
    ];
  }

  /// Resolves a release tag (trying `v<version>` then `<version>`) to its
  /// commit SHA when no compile-time or stored commit SHA is available.
  static Future<String?> fetchTagCommitSha(
    GitHubRepoSpec repo,
    String version, {
    http.Client? client,
  }) async {
    final httpClient = _resolveClient(client);
    final clean = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    if (clean.isEmpty) return null;
    for (final candidate in ['v$clean', clean]) {
      final uri = Uri.https(
        'api.github.com',
        '/repos/${repo.owner}/${repo.repo}/commits/$candidate',
      );
      final res = await httpClient.get(uri, headers: _headers);
      // GitHub returns 422 ("No commit found for SHA") when a tag/ref does not
      // exist in an existing repository, and 404 when the repository/ref is missing.
      if (res.statusCode == 404 || res.statusCode == 422) continue;
      _ensureSuccess(res, uri);
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final sha = AppBuildInfo.normalizeSha(json['sha'] as String?);
      if (sha != null) return sha;
    }
    return null;
  }

  /// Compares [base] commit/tag against [head] commit/branch. Falls back to
  /// listing recent commits on [repo.branch] if GitHub reports unrelated/missing
  /// history (404).
  static Future<CommitComparison> compareCommits(
    GitHubRepoSpec repo, {
    required String base,
    required String head,
    http.Client? client,
  }) async {
    final httpClient = _resolveClient(client);
    final uri = Uri.https(
      'api.github.com',
      '/repos/${repo.owner}/${repo.repo}/compare/$base...$head',
    );
    final res = await httpClient.get(uri, headers: _headers);
    if (res.statusCode == 404 || res.statusCode == 422) {
      final commits = await fetchCommits(repo, perPage: 20, client: httpClient);
      final headCommit = commits.firstOrNull;
      return CommitComparison(
        baseSha: base,
        headSha: headCommit?.sha ?? head,
        aheadBy: commits.length,
        status: 'diverged',
        compareUrl: repo.branchUrl(),
        commits: commits,
      );
    }
    _ensureSuccess(res, uri);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final rawCommits = json['commits'] as List<dynamic>? ?? const [];
    final commits = [
      for (final item in rawCommits.whereType<Map<String, dynamic>>())
        ?parseCommit(item),
    ].reversed.toList();
    final baseCommit = json['base_commit'] as Map<String, dynamic>?;
    final headCommit = commits.firstOrNull;
    return CommitComparison(
      baseSha: (baseCommit?['sha'] as String?) ?? base,
      headSha: headCommit?.sha ?? head,
      aheadBy: (json['ahead_by'] as num?)?.toInt() ?? commits.length,
      behindBy: (json['behind_by'] as num?)?.toInt() ?? 0,
      status: (json['status'] as String?) ?? 'ahead',
      compareUrl: (json['html_url'] as String?) ?? repo.branchUrl(),
      commits: commits,
    );
  }

  /// Best-effort lookup of the GitHub Actions run URL for [headSha].
  static Future<String?> fetchLatestWorkflowRunUrl(
    GitHubRepoSpec repo, {
    required String headSha,
    http.Client? client,
  }) async {
    try {
      final httpClient = _resolveClient(client);
      final uri = Uri.https(
        'api.github.com',
        '/repos/${repo.owner}/${repo.repo}/actions/runs',
        {'head_sha': headSha, 'per_page': '5'},
      );
      final res = await httpClient.get(uri, headers: _headers);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final runs = (json['workflow_runs'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (runs.isEmpty) return null;
      final preferred = runs.firstWhere(
        (r) => r['conclusion'] == 'success',
        orElse: () => runs.first,
      );
      final htmlUrl = preferred['html_url'] as String?;
      return (htmlUrl != null && htmlUrl.isNotEmpty) ? htmlUrl : null;
    } catch (_) {
      return null;
    }
  }
}
