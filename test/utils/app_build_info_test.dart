import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/app_build_info.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('app_build_info_test');
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('shortSha trims hashes to 7 characters', () {
    expect(AppBuildInfo.shortSha('50df5bcb6bf2a645714b7ab2a036c8778b01eb39'), '50df5bc');
    expect(AppBuildInfo.shortSha('abc123'), 'abc123');
  });

  test('normalizeSha accepts 7-40 hex chars and rejects invalid values', () {
    expect(AppBuildInfo.normalizeSha(' 50df5bcb '), '50df5bcb');
    expect(AppBuildInfo.normalizeSha('main'), isNull);
    expect(AppBuildInfo.normalizeSha('abc123'), isNull);
    expect(AppBuildInfo.normalizeSha('zzzzzzz'), isNull);
  });

  test('resolves commit SHA and branch from a .git directory with ref', () async {
    final gitDir = await Directory(p.join(tempDir.path, '.git')).create();
    await File(p.join(gitDir.path, 'HEAD')).writeAsString('ref: refs/heads/better-mangayomi\n');
    final refFile = File(p.join(gitDir.path, 'refs', 'heads', 'better-mangayomi'));
    await refFile.parent.create(recursive: true);
    await refFile.writeAsString('0123456789abcdef0123456789abcdef01234567\n');

    final nested = await Directory(p.join(tempDir.path, 'build', 'macos')).create(recursive: true);

    expect(
      AppBuildInfo.resolveLocalGitCommit(startPath: nested.path, checkGitCheckout: true),
      '0123456789abcdef0123456789abcdef01234567',
    );
    expect(
      AppBuildInfo.resolveLocalGitBranch(startPath: nested.path, checkGitCheckout: true),
      'better-mangayomi',
    );
  });

  test('resolves commit SHA from packed-refs and detached HEAD', () async {
    final gitDir = await Directory(p.join(tempDir.path, '.git')).create();
    await File(p.join(gitDir.path, 'HEAD')).writeAsString('ref: refs/heads/main\n');
    await File(p.join(gitDir.path, 'packed-refs')).writeAsString(
      '# pack-refs with: peeled fully-peeled\n'
      'fedcba9876543210fedcba9876543210fedcba98 refs/heads/main\n',
    );

    expect(
      AppBuildInfo.resolveLocalGitCommit(startPath: tempDir.path, checkGitCheckout: true),
      'fedcba9876543210fedcba9876543210fedcba98',
    );

    await File(p.join(gitDir.path, 'HEAD')).writeAsString('abcdef0123456789abcdef0123456789abcdef01\n');
    expect(
      AppBuildInfo.resolveLocalGitCommit(startPath: tempDir.path, checkGitCheckout: true),
      'abcdef0123456789abcdef0123456789abcdef01',
    );
  });

  test('effectiveInstalledCommit trusts stored SHA only for matching version', () async {
    final gitDir = await Directory(p.join(tempDir.path, '.git')).create();
    await File(p.join(gitDir.path, 'HEAD')).writeAsString('1111111111111111111111111111111111111111\n');

    expect(
      AppBuildInfo.effectiveInstalledCommit(
        appVersion: '0.9.96',
        settingsCommitSha: '2222222222222222222222222222222222222222',
        settingsCommitVersion: '0.9.96',
        startPath: tempDir.path,
        checkGitCheckout: true,
      ),
      '2222222222222222222222222222222222222222',
    );

    expect(
      AppBuildInfo.effectiveInstalledCommit(
        appVersion: '0.9.97',
        settingsCommitSha: '2222222222222222222222222222222222222222',
        settingsCommitVersion: '0.9.96',
        startPath: tempDir.path,
        checkGitCheckout: true,
      ),
      '1111111111111111111111111111111111111111',
    );
  });
}
