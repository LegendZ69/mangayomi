import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    PackageInfo.setMockInitialValues(
      appName: 'Mangayomi',
      packageName: 'com.kodjodevf.mangayomi',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  // "No new updates" for these told the reader they were up to date.
  test('a check GitHub refuses is a failure, not "up to date"', () async {
    final client = MockClient(
      (_) async => http.Response('{"message":"API rate limit exceeded"}', 403),
    );
    await expectLater(
      performManualUpdateCheck(client: client),
      throwsA(isA<HttpException>()),
    );
  });

  test('a check that cannot connect is a failure', () async {
    final client = MockClient(
      (request) async => throw http.ClientException('offline', request.url),
    );
    await expectLater(
      performManualUpdateCheck(client: client),
      throwsA(isA<http.ClientException>()),
    );
  });

  test('the version running is up to date', () async {
    final client = MockClient(
      (_) async =>
          http.Response(jsonEncode({'tag_name': 'v1.0.0', 'assets': []}), 200),
    );
    expect(await performManualUpdateCheck(client: client), isNull);
  });

  test('pre-releases are checked when preReleases channel is selected', () async {
    final client = MockClient((req) async {
      expect(req.url.path, '/repos/LegendZ69/mangayomi/releases');
      return http.Response(
        jsonEncode([
          {
            'tag_name': 'v1.1.0-beta.1',
            'prerelease': true,
            'draft': false,
            'html_url': 'https://github.com/LegendZ69/mangayomi/releases/tag/v1.1.0-beta.1',
            'body': '* feat: beta',
            'assets': [
              {
                'name': 'Mangayomi-v1.1.0-beta.1-macos.dmg',
                'browser_download_url': 'https://example.org/app.dmg',
                'size': 1000,
              },
              {
                'name': 'Mangayomi-v1.1.0-beta.1-windows.exe',
                'browser_download_url': 'https://example.org/app.exe',
                'size': 1000,
              },
              {
                'name': 'Mangayomi-v1.1.0-beta.1-linux.AppImage',
                'browser_download_url': 'https://example.org/app.AppImage',
                'size': 1000,
              },
              {
                'name': 'Mangayomi-v1.1.0-beta.1-android-arm64-v8a.apk',
                'browser_download_url': 'https://example.org/app.apk',
                'size': 1000,
              },
              {
                'name': 'Mangayomi-v1.1.0-beta.1-ios.ipa',
                'browser_download_url': 'https://example.org/app.ipa',
                'size': 1000,
              },
            ],
          },
        ]),
        200,
      );
    });

    final update = await performManualUpdateCheck(
      client: client,
      repo: const GitHubRepoSpec(owner: 'LegendZ69', repo: 'mangayomi'),
      channel: AppUpdateChannel.preReleases,
    );
    expect(update, isNotNull);
    expect(update!.version, '1.1.0-beta.1');
    expect(update.isPreRelease, isTrue);
    expect(update.repository, 'LegendZ69/mangayomi');
  });

  test('latestCommit channel detects commits ahead of the current version tag', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/repos/LegendZ69/mangayomi/releases') {
        return http.Response(jsonEncode([]), 200);
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/better-mangayomi') {
        return http.Response(
          jsonEncode({
            'sha': '2222222222222222222222222222222222222222',
            'html_url': 'https://github.com/LegendZ69/mangayomi/commit/2222222',
            'commit': {
              'message': 'Latest commit title',
              'author': {'name': 'LegendZ69', 'date': '2026-12-08T01:00:00Z'},
            },
          }),
          200,
        );
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/v1.0.0') {
        return http.Response(
          jsonEncode({'sha': '1111111111111111111111111111111111111111'}),
          200,
        );
      }
      if (req.url.path.contains('/compare/')) {
        return http.Response(
          jsonEncode({
            'status': 'ahead',
            'ahead_by': 2,
            'behind_by': 0,
            'html_url': 'https://github.com/LegendZ69/mangayomi/compare/1111111...2222222',
            'base_commit': {'sha': '1111111111111111111111111111111111111111'},
            'commits': [
              {
                'sha': 'aaaaaaa',
                'html_url': 'https://github.com/LegendZ69/mangayomi/commit/aaaaaaa',
                'commit': {
                  'message': 'First change',
                  'author': {'name': 'LegendZ69', 'date': '2026-12-07T01:00:00Z'},
                },
              },
              {
                'sha': '2222222222222222222222222222222222222222',
                'html_url': 'https://github.com/LegendZ69/mangayomi/commit/2222222',
                'commit': {
                  'message': 'Latest commit title',
                  'author': {'name': 'LegendZ69', 'date': '2026-12-08T01:00:00Z'},
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/actions/runs')) {
        return http.Response(
          jsonEncode({
            'workflow_runs': [
              {
                'conclusion': 'success',
                'html_url': 'https://github.com/LegendZ69/mangayomi/actions/runs/999',
              },
            ],
          }),
          200,
        );
      }
      return http.Response('Not Found', 404);
    });

    final update = await performManualUpdateCheck(
      client: client,
      repo: const GitHubRepoSpec(
        owner: 'LegendZ69',
        repo: 'mangayomi',
        branch: 'better-mangayomi',
      ),
      channel: AppUpdateChannel.latestCommit,
    );

    expect(update, isNotNull);
    expect(update!.isCommitUpdate, isTrue);
    expect(update.commitsAhead, 2);
    expect(update.commitSha, '2222222222222222222222222222222222222222');
    expect(update.currentCommitSha, '1111111111111111111111111111111111111111');
    expect(update.commits.first.title, 'Latest commit title');
    expect(update.workflowRunUrl, 'https://github.com/LegendZ69/mangayomi/actions/runs/999');
  });

  test('performManualCommitCheck returns null when branch head matches baseline', () async {
    const sha = '1111111111111111111111111111111111111111';
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/releases')) {
        return http.Response(jsonEncode([]), 200);
      }
      if (req.url.path.endsWith('/commits/main') ||
          req.url.path.endsWith('/commits/v1.0.0')) {
        return http.Response(
          jsonEncode({
            'sha': sha,
            'html_url': 'https://github.com/kodjodevf/mangayomi/commit/$sha',
            'commit': {
              'message': 'Release 1.0.0',
              'author': {'name': 'kodjodevf', 'date': '2026-12-01T00:00:00Z'},
            },
          }),
          200,
        );
      }
      return http.Response('Not Found', 404);
    });

    expect(await performManualCommitCheck(client: client), isNull);
  });

  test('performManualCommitCheck succeeds when version tag returns 422 on GitHub', () async {
    const repo = GitHubRepoSpec(owner: 'LegendZ69', repo: 'mangayomi', branch: 'main');
    final client = MockClient((req) async {
      if (req.url.path == '/repos/LegendZ69/mangayomi/releases') {
        return http.Response('[]', 200);
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/main') {
        return http.Response(
          jsonEncode({
            'sha': '1fb0aaab343a402988c999c5bb722ba214e47c1e',
            'html_url': 'https://github.com/LegendZ69/mangayomi/commit/1fb0aaa',
            'commit': {
              'message': 'Latest commit on main',
              'author': {'name': 'LegendZ69', 'date': '2026-12-08T01:00:00Z'},
            },
          }),
          200,
        );
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/v1.0.0' ||
          req.url.path == '/repos/LegendZ69/mangayomi/commits/1.0.0') {
        return http.Response(
          '{"message":"No commit found for SHA: v1.0.0"}',
          422,
        );
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits') {
        return http.Response(
          jsonEncode([
            {
              'sha': '1fb0aaab343a402988c999c5bb722ba214e47c1e',
              'html_url': 'https://github.com/LegendZ69/mangayomi/commit/1fb0aaa',
              'commit': {
                'message': 'Latest commit on main',
                'author': {'name': 'LegendZ69', 'date': '2026-12-08T01:00:00Z'},
              },
            },
          ]),
          200,
        );
      }
      if (req.url.path.endsWith('/actions/runs')) {
        return http.Response(jsonEncode({'workflow_runs': []}), 200);
      }
      return http.Response('Not Found', 404);
    });

    final update = await performManualCommitCheck(client: client, repo: repo);
    expect(update, isNotNull);
    expect(update!.isCommitUpdate, isTrue);
    expect(update.commitSha, '1fb0aaab343a402988c999c5bb722ba214e47c1e');
    expect(update.commits.single.title, 'Latest commit on main');
  });

  test('fetchCommitHistorySnapshot keeps commits when tag lookup returns 422 and computes ahead locally when base is in page', () async {
    const repo = GitHubRepoSpec(owner: 'LegendZ69', repo: 'mangayomi', branch: 'main');
    var compareCalled = false;
    final client = MockClient((req) async {
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits') {
        return http.Response(
          jsonEncode([
            {
              'sha': '2222222222222222222222222222222222222222',
              'html_url': 'https://github.com/LegendZ69/mangayomi/commit/2222222',
              'commit': {
                'message': 'Head commit',
                'author': {'name': 'LegendZ69', 'date': '2026-12-08T01:00:00Z'},
              },
            },
            {
              'sha': '1111111111111111111111111111111111111111',
              'html_url': 'https://github.com/LegendZ69/mangayomi/commit/1111111',
              'commit': {
                'message': 'Tagged release commit',
                'author': {'name': 'LegendZ69', 'date': '2026-12-07T01:00:00Z'},
              },
            },
          ]),
          200,
        );
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/v1.0.0') {
        return http.Response('{"message":"No commit found for SHA: v1.0.0"}', 422);
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/1.0.0') {
        return http.Response(
          jsonEncode({'sha': '1111111111111111111111111111111111111111'}),
          200,
        );
      }
      if (req.url.path.contains('/compare/')) {
        compareCalled = true;
        return http.Response('Should not be needed', 500);
      }
      return http.Response('Not Found', 404);
    });

    final snapshot = await fetchCommitHistorySnapshot(repo: repo, client: client);
    expect(snapshot.commits, hasLength(2));
    expect(snapshot.aheadCount, 1);
    expect(snapshot.hasNewerCommits, isTrue);
    expect(compareCalled, isFalse);
  });

  test('latestCommit channel matches rolling nightly release by commit marker in body', () async {
    const headSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const baseSha = '1111111111111111111111111111111111111111';
    final client = MockClient((req) async {
      if (req.url.path == '/repos/LegendZ69/mangayomi/releases') {
        return http.Response(
          jsonEncode([
            {
              'tag_name': 'nightly',
              'prerelease': true,
              'draft': false,
              'target_commitish': 'better-mangayomi',
              'html_url': 'https://github.com/LegendZ69/mangayomi/releases/tag/nightly',
              'body': 'Automated macOS build.\n\ncommit: $headSha\n',
              'assets': [
                {
                  'name': 'Better_Mangayomi_macos.app.tar.gz',
                  'browser_download_url': 'https://example.org/Better_Mangayomi_macos.app.tar.gz',
                  'size': 120000000,
                },
                {
                  'name': 'Mangayomi-nightly-windows.zip',
                  'browser_download_url': 'https://example.org/windows.zip',
                  'size': 90000000,
                },
                {
                  'name': 'Mangayomi-nightly-linux.AppImage',
                  'browser_download_url': 'https://example.org/linux.AppImage',
                  'size': 90000000,
                },
              ],
            },
          ]),
          200,
        );
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/better-mangayomi') {
        return http.Response(
          jsonEncode({
            'sha': headSha,
            'html_url': 'https://github.com/LegendZ69/mangayomi/commit/$headSha',
            'commit': {
              'message': 'Fast updater',
              'author': {'name': 'LegendZ69', 'date': '2026-12-15T12:00:00Z'},
            },
          }),
          200,
        );
      }
      if (req.url.path == '/repos/LegendZ69/mangayomi/commits/v1.0.0') {
        return http.Response(jsonEncode({'sha': baseSha}), 200);
      }
      if (req.url.path.contains('/compare/')) {
        return http.Response(
          jsonEncode({
            'status': 'ahead',
            'ahead_by': 1,
            'behind_by': 0,
            'html_url': 'https://github.com/LegendZ69/mangayomi/compare/$baseSha...$headSha',
            'base_commit': {'sha': baseSha},
            'commits': [
              {
                'sha': headSha,
                'html_url': 'https://github.com/LegendZ69/mangayomi/commit/$headSha',
                'commit': {
                  'message': 'Fast updater',
                  'author': {'name': 'LegendZ69', 'date': '2026-12-15T12:00:00Z'},
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/actions/runs')) {
        return http.Response(jsonEncode({'workflow_runs': []}), 200);
      }
      return http.Response('Not Found', 404);
    });

    final update = await performManualUpdateCheck(
      client: client,
      repo: const GitHubRepoSpec(
        owner: 'LegendZ69',
        repo: 'mangayomi',
        branch: 'better-mangayomi',
      ),
      channel: AppUpdateChannel.latestCommit,
    );
    expect(update, isNotNull);
    expect(update!.isCommitUpdate, isTrue);
    expect(update.assets, isNotEmpty);
    expect(
      update.assets.first.fileName,
      'Better_Mangayomi_macos.app.tar.gz',
    );
  });
}
