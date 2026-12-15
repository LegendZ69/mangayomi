import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/services/app_update/github_update_service.dart';

void main() {
  group('GitHubRepoSpec', () {
    test('parses owner/repo, full GitHub URLs, and .git suffix', () {
      expect(
        GitHubRepoSpec.tryParse('LegendZ69/mangayomi', branch: 'better-mangayomi'),
        const GitHubRepoSpec(
          owner: 'LegendZ69',
          repo: 'mangayomi',
          branch: 'better-mangayomi',
        ),
      );
      expect(
        GitHubRepoSpec.tryParse('https://github.com/kodjodevf/Mangayomi.git/'),
        const GitHubRepoSpec(owner: 'kodjodevf', repo: 'Mangayomi'),
      );
      expect(GitHubRepoSpec.tryParse('not-a-repo'), isNull);
      expect(GitHubRepoSpec.tryParse('https://example.com/a/b'), isNull);
      expect(GitHubRepoSpec.tryParse('a/b/c'), isNull);
    });

    test('validates branch names', () {
      expect(GitHubRepoSpec.isValidBranch('main'), isTrue);
      expect(GitHubRepoSpec.isValidBranch('feat/update-check'), isTrue);
      expect(GitHubRepoSpec.isValidBranch('../secret'), isFalse);
      expect(GitHubRepoSpec.isValidBranch(''), isFalse);
    });

    test('defaults to yxxyun/mangayomi, honors BUILD_REPO, and migrates retired upstream', () {
      expect(
        GitHubRepoSpec.resolve(null),
        const GitHubRepoSpec(owner: 'yxxyun', repo: 'mangayomi'),
      );
      expect(
        UpdateRepoPreset.presets.map((p) => p.slug),
        ['yxxyun/mangayomi', 'LegendZ69/mangayomi'],
      );
      expect(
        GitHubRepoSpec.defaultSpec(buildRepoOverride: 'custom/fork', branch: 'dev'),
        const GitHubRepoSpec(owner: 'custom', repo: 'fork', branch: 'dev'),
      );
      expect(
        GitHubRepoSpec.defaultSpec(buildRepoOverride: 'kodjodevf/mangayomi'),
        const GitHubRepoSpec(owner: 'yxxyun', repo: 'mangayomi'),
      );
      expect(GitHubRepoSpec.isRetiredSlug('kodjodevf/mangayomi'), isTrue);
      expect(GitHubRepoSpec.isRetiredSlug('https://github.com/KodjoDevF/Mangayomi.git'), isTrue);
      expect(GitHubRepoSpec.isRetiredSlug('yxxyun/mangayomi'), isFalse);
      expect(
        GitHubRepoSpec.resolveConfigured('kodjodevf/mangayomi', branch: 'main'),
        const GitHubRepoSpec(owner: 'yxxyun', repo: 'mangayomi', branch: 'main'),
      );
      expect(
        GitHubRepoSpec.resolveConfigured('someone/custom', branch: 'dev'),
        const GitHubRepoSpec(owner: 'someone', repo: 'custom', branch: 'dev'),
      );
      expect(
        const GitHubRepoSpec(owner: 'yxxyun', repo: 'mangayomi')
            .sourceArchiveUri('ded4c76')
            .toString(),
        'https://codeload.github.com/yxxyun/mangayomi/tar.gz/ded4c76',
      );
      expect(
        const GitHubRepoSpec(owner: 'yxxyun', repo: 'mangayomi')
            .sourceArchiveUri('ded4c76', zip: true)
            .toString(),
        'https://codeload.github.com/yxxyun/mangayomi/zip/ded4c76',
      );
      const escapedCommit = CommitInfo(
        sha: 'ded4c76',
        message: r'ci: publish workflow\n\nBody line 1\nBody line 2',
        authorName: 'yxxyun',
        url: 'https://github.com/yxxyun/mangayomi/commit/ded4c76',
      );
      expect(escapedCommit.title, 'ci: publish workflow');
      expect(escapedCommit.body, 'Body line 1\nBody line 2');
    });
  });

  group('GitHubUpdateService', () {
    const repo = GitHubRepoSpec(owner: 'LegendZ69', repo: 'mangayomi');

    test('fetchReleases skips drafts and keeps pre-release & SHA metadata', () async {
      final client = MockClient((req) async {
        expect(req.url.path, '/repos/LegendZ69/mangayomi/releases');
        return http.Response(
          jsonEncode([
            {
              'tag_name': 'v0.9.98-draft',
              'draft': true,
              'prerelease': false,
              'assets': [],
            },
            {
              'tag_name': 'v0.9.97-beta.1',
              'draft': false,
              'prerelease': true,
              'target_commitish': 'abcdef1234567',
              'published_at': '2026-12-01T10:00:00Z',
              'html_url': 'https://github.com/LegendZ69/mangayomi/releases/tag/v0.9.97-beta.1',
              'body': '* feat: desktop updater',
              'assets': [
                {
                  'name': 'Mangayomi-v0.9.97-beta.1-macos.dmg',
                  'browser_download_url': 'https://example.org/Mangayomi.dmg',
                  'size': 42000000,
                },
              ],
            },
            {
              'tag_name': 'v0.9.96',
              'draft': false,
              'prerelease': false,
              'target_commitish': 'main',
              'html_url': 'https://github.com/LegendZ69/mangayomi/releases/tag/v0.9.96',
              'body': 'Stable release',
              'assets': [],
            },
          ]),
          200,
        );
      });

      final releases = await GitHubUpdateService.fetchReleases(repo, client: client);
      expect(releases, hasLength(2));
      expect(releases.first.version, '0.9.97-beta.1');
      expect(releases.first.isPreRelease, isTrue);
      expect(releases.first.commitSha, 'abcdef1234567');
      expect(releases.first.assets.single.fileName, 'Mangayomi-v0.9.97-beta.1-macos.dmg');
      expect(releases.last.commitSha, isNull);
    });

    test('fetchReleases throws GitHubApiException on 404 and returns empty list on 200 []', () async {
      final emptyClient = MockClient((_) async => http.Response('[]', 200));
      expect(await GitHubUpdateService.fetchReleases(repo, client: emptyClient), isEmpty);

      final missingRepo = MockClient(
        (_) async => http.Response('{"message":"Not Found"}', 404),
      );
      await expectLater(
        GitHubUpdateService.fetchReleases(repo, client: missingRepo),
        throwsA(
          isA<GitHubApiException>()
              .having((e) => e.statusCode, 'statusCode', 404)
              .having((e) => e.isNotFound, 'isNotFound', isTrue),
        ),
      );
    });

    test('fetchLatestRelease returns null on 404 and throws GitHubApiException on 403 rate limit', () async {
      final notFound = MockClient((_) async => http.Response('{"message":"Not Found"}', 404));
      expect(await GitHubUpdateService.fetchLatestRelease(repo, client: notFound), isNull);

      final rateLimited = MockClient(
        (_) async => http.Response(
          '{"message":"API rate limit exceeded"}',
          403,
          headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '1796700000'},
        ),
      );
      await expectLater(
        GitHubUpdateService.fetchLatestRelease(repo, client: rateLimited),
        throwsA(
          isA<GitHubApiException>()
              .having((e) => e.isRateLimited, 'isRateLimited', isTrue)
              .having((e) => e.statusCode, 'statusCode', 403),
        ),
      );
    });

    test('compareCommits reverses commits newest-first and falls back on 404', () async {
      final compareClient = MockClient((req) async {
        expect(req.url.path, '/repos/LegendZ69/mangayomi/compare/1111111...2222222');
        return http.Response(
          jsonEncode({
            'status': 'ahead',
            'ahead_by': 2,
            'behind_by': 0,
            'html_url': 'https://github.com/LegendZ69/mangayomi/compare/1111111...2222222',
            'base_commit': {'sha': '1111111'},
            'commits': [
              {
                'sha': 'aaaaaaa',
                'html_url': 'https://github.com/LegendZ69/mangayomi/commit/aaaaaaa',
                'commit': {
                  'message': 'First commit\n\nDetails',
                  'author': {'name': 'Alice', 'date': '2026-12-01T10:00:00Z'},
                },
              },
              {
                'sha': '2222222',
                'html_url': 'https://github.com/LegendZ69/mangayomi/commit/2222222',
                'commit': {
                  'message': 'Second commit',
                  'author': {'name': 'Bob', 'date': '2026-12-02T10:00:00Z'},
                },
              },
            ],
          }),
          200,
        );
      });

      final diff = await GitHubUpdateService.compareCommits(
        repo,
        base: '1111111',
        head: '2222222',
        client: compareClient,
      );
      expect(diff.aheadBy, 2);
      expect(diff.commits.map((c) => c.title), ['Second commit', 'First commit']);

      final divergedClient = MockClient((req) async {
        if (req.url.path.contains('/compare/')) {
          return http.Response('{"message":"Not Found"}', 404);
        }
        return http.Response(
          jsonEncode([
            {
              'sha': '3333333',
              'html_url': 'https://github.com/LegendZ69/mangayomi/commit/3333333',
              'commit': {
                'message': 'Fork commit',
                'author': {'name': 'LegendZ69', 'date': '2026-12-03T10:00:00Z'},
              },
            },
          ]),
          200,
        );
      });
      final diverged = await GitHubUpdateService.compareCommits(
        repo,
        base: '1111111',
        head: '3333333',
        client: divergedClient,
      );
      expect(diverged.status, 'diverged');
      expect(diverged.commits.single.title, 'Fork commit');
    });

    test('fetchTagCommitSha tries v<version> then <version> and ignores 404 and 422', () async {
      final seen = <String>[];
      final client = MockClient((req) async {
        seen.add(req.url.path);
        if (req.url.path.endsWith('/commits/v0.9.96')) {
          return http.Response('{"message":"No commit found for SHA: v0.9.96"}', 422);
        }
        return http.Response(jsonEncode({'sha': '50df5bcb6bf2a645714b7ab2a036c8778b01eb39'}), 200);
      });
      final sha = await GitHubUpdateService.fetchTagCommitSha(repo, '0.9.96', client: client);
      expect(sha, '50df5bcb6bf2a645714b7ab2a036c8778b01eb39');
      expect(seen, [
        '/repos/LegendZ69/mangayomi/commits/v0.9.96',
        '/repos/LegendZ69/mangayomi/commits/0.9.96',
      ]);

      final missingBoth = MockClient(
        (_) async => http.Response('{"message":"No commit found for SHA: v0.9.96"}', 422),
      );
      expect(
        await GitHubUpdateService.fetchTagCommitSha(repo, '0.9.96', client: missingBoth),
        isNull,
      );
    });

    test('compareCommits falls back on 422 missing ref as well as 404', () async {
      final client = MockClient((req) async {
        if (req.url.path.contains('/compare/')) {
          return http.Response('{"message":"No commit found for SHA"}', 422);
        }
        return http.Response(
          jsonEncode([
            {
              'sha': '4444444',
              'html_url': 'https://github.com/LegendZ69/mangayomi/commit/4444444',
              'commit': {
                'message': 'Latest fork commit',
                'author': {'name': 'LegendZ69', 'date': '2026-12-08T01:00:00Z'},
              },
            },
          ]),
          200,
        );
      });
      final result = await GitHubUpdateService.compareCommits(
        repo,
        base: '0000000',
        head: '4444444',
        client: client,
      );
      expect(result.status, 'diverged');
      expect(result.commits.single.title, 'Latest fork commit');
    });
  });
}
