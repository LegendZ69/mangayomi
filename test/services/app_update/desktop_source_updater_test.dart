import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/services/app_update/desktop_app_updater.dart';
import 'package:mangayomi/services/app_update/desktop_source_updater.dart';
import 'package:mangayomi/services/app_update/github_update_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('DesktopSourceUpdater helpers', () {
    test('findFlutterExecutable checks FLUTTER_ROOT, PATH, and HOME/development/flutter', () {
      expect(
        DesktopSourceUpdater.findFlutterExecutable(
          environment: {'HOME': '/Users/tester', 'PATH': '/usr/bin:/bin'},
          fileExists: (path) => path == '/Users/tester/development/flutter/bin/flutter',
          isWindows: false,
        ),
        '/Users/tester/development/flutter/bin/flutter',
      );
      expect(
        DesktopSourceUpdater.findFlutterExecutable(
          environment: {'FLUTTER_ROOT': '/opt/sdk/flutter', 'PATH': ''},
          fileExists: (path) => path == '/opt/sdk/flutter/bin/flutter',
          isWindows: false,
        ),
        '/opt/sdk/flutter/bin/flutter',
      );
      expect(
        DesktopSourceUpdater.findFlutterExecutable(
          environment: {'HOME': '/Users/tester', 'PATH': '/usr/bin'},
          fileExists: (_) => false,
          isWindows: false,
        ),
        isNull,
      );
    });

    test('buildEnvironment prepends Flutter, cargo, Homebrew, and UTF-8 locale on macOS/Linux', () {
      final env = DesktopSourceUpdater.buildEnvironment(
        flutterExecutable: '/Users/tester/development/flutter/bin/flutter',
        baseEnvironment: {'HOME': '/Users/tester', 'PATH': '/usr/bin:/bin'},
        isWindows: false,
      );
      final pathParts = env['PATH']!.split(':');
      expect(pathParts.first, '/Users/tester/development/flutter/bin');
      expect(pathParts, contains('/Users/tester/.cargo/bin'));
      expect(pathParts, contains('/opt/homebrew/bin'));
      expect(env['LANG'], 'en_US.UTF-8');
      expect(env['LC_ALL'], 'en_US.UTF-8');
    });

    test('readPubspecVersion extracts clean version without build number', () async {
      final temp = await Directory.systemTemp.createTemp('pubspec_test');
      addTearDown(() => temp.delete(recursive: true));
      final pubspec = File(p.join(temp.path, 'pubspec.yaml'));
      await pubspec.writeAsString('name: mangayomi\nversion: 0.9.97+130\n');
      expect(DesktopSourceUpdater.readPubspecVersion(pubspec), '0.9.97');
    });

    test('stripDevDependencies removes dev_dependencies while keeping other sections intact', () {
      const sample = '''
name: mangayomi
version: 0.9.2+120
dependencies:
  flutter:
    sdk: flutter
dependency_overrides:
  html: 0.15.4
dev_dependencies:
  flutter_test:
    sdk: flutter
  riverpod_generator: ^4.0.0
  isar_community_generator:
    git:
      url: https://github.com/kodjodevf/isar-community-generator.git
      ref: v3
flutter:
  uses-material-design: true
''';
      final stripped = DesktopSourceUpdater.stripDevDependencies(sample);
      expect(stripped, contains('dependencies:'));
      expect(stripped, contains('dependency_overrides:'));
      expect(stripped, contains('html: 0.15.4'));
      expect(stripped, contains('flutter:'));
      expect(stripped, contains('uses-material-design: true'));
      expect(stripped, isNot(contains('dev_dependencies:')));
      expect(stripped, isNot(contains('riverpod_generator')));
      expect(stripped, isNot(contains('isar_community_generator')));
    });

    test('extractGitDependencies and mergeDependencyOverrides preserve existing overrides', () {
      const sample = '''
name: mangayomi
dependencies:
  m_extension_server:
    git:
      url: https://github.com/kodjodevf/m_extension_server.git
  device_info_plus: ^13.2.0
dependency_overrides:
  html: 0.15.4
  device_info_plus:
    git:
      url: https://github.com/kodjodevf/plus_plugins.git
      path: packages/device_info_plus/device_info_plus
      ref: main
flutter:
  generate: true
''';
      final deps = DesktopSourceUpdater.extractGitDependencies(sample);
      expect(deps.map((d) => d.packageName), ['m_extension_server', 'device_info_plus']);
      expect(deps.first.repoName, 'm_extension_server');
      expect(deps.last.repoName, 'plus_plugins');
      expect(deps.last.subPath, 'packages/device_info_plus/device_info_plus');

      final merged = DesktopSourceUpdater.mergeDependencyOverrides(sample, {
        'm_extension_server': '/Users/tester/.pub-cache/git/m_extension_server-abc123',
      });
      expect(merged, contains('html: 0.15.4'));
      expect(merged, contains('device_info_plus:'));
      expect(
        merged,
        contains("path: '/Users/tester/.pub-cache/git/m_extension_server-abc123'"),
      );
      expect(merged, contains('flutter:\n  generate: true'));
    });

    test('findCachedPubGitCheckout locates newest cached checkout matching repo and subpath', () async {
      final cache = await Directory.systemTemp.createTemp('pub_cache_test');
      addTearDown(() => cache.delete(recursive: true));
      final repoDir = await Directory(
        p.join(cache.path, 'git', 'm_extension_server-95343eeb'),
      ).create(recursive: true);
      await File(p.join(repoDir.path, 'pubspec.yaml')).writeAsString('name: m_extension_server\n');

      final found = DesktopSourceUpdater.findCachedPubGitCheckout(
        repoName: 'm_extension_server',
        pubCacheDir: cache,
      );
      expect(found?.path, repoDir.path);
    });

    test('extractLockedHostedVersions and mergeVersionOverrides pin codegen packages', () {
      const sampleLock = '''
packages:
  flutter_riverpod:
    dependency: "direct main"
    description:
      name: flutter_riverpod
      url: "https://pub.dev"
    source: hosted
    version: "3.1.0"
  m_extension_server:
    dependency: "direct main"
    description:
      url: "https://github.com/kodjodevf/m_extension_server.git"
    source: git
    version: "0.1.2"
  riverpod:
    dependency: transitive
    description:
      name: riverpod
      url: "https://pub.dev"
    source: hosted
    version: "3.1.0"
  riverpod_annotation:
    dependency: "direct main"
    description:
      name: riverpod_annotation
      url: "https://pub.dev"
    source: hosted
    version: "4.0.0"
''';
      final locked = DesktopSourceUpdater.extractLockedHostedVersions(sampleLock);
      expect(locked, {
        'flutter_riverpod': '3.1.0',
        'riverpod': '3.1.0',
        'riverpod_annotation': '4.0.0',
      });
      expect(locked.containsKey('m_extension_server'), isFalse);

      const pubspec = '''
name: mangayomi
dependency_overrides:
  html: 0.15.4
flutter:
  generate: true
''';
      final merged = DesktopSourceUpdater.mergeVersionOverrides(pubspec, {
        'riverpod': '3.1.0',
        'flutter_riverpod': '3.1.0',
      });
      expect(merged, contains('html: 0.15.4'));
      expect(merged, contains("riverpod: '3.1.0'"));
      expect(merged, contains("flutter_riverpod: '3.1.0'"));
      expect(merged, contains('flutter:\n  generate: true'));
    });
  });

  group('DesktopSourceUpdater.updateToCommit', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('source_updater_test');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('downloads commit archive, builds macOS release, and swaps installed .app bundle', () async {
      final appsDir = await Directory(p.join(tempDir.path, 'Applications')).create();
      final currentExe = p.join(
        appsDir.path,
        'Better Mangayomi.app',
        'Contents',
        'MacOS',
        'mangayomi',
      );
      await File(currentExe).parent.create(recursive: true);
      await File(currentExe).writeAsString('old-binary');

      final workDir = Directory(p.join(tempDir.path, 'work'));
      final stages = <SourceUpdateStage>[];
      final recordedCommands = <List<String>>[];
      String? persistedVersion;
      var exited = false;
      var swapScriptStarted = false;

      final desktopUpdater = DesktopAppUpdater(
        executablePath: currentExe,
        currentPid: 4242,
        exitApp: () => exited = true,
        runProcess: (exe, args, {workingDirectory}) async {
          if (exe == 'ditto') {
            final dest = Directory(args[1]);
            await Directory(p.join(dest.path, 'Contents', 'MacOS')).create(recursive: true);
            await File(p.join(dest.path, 'Contents', 'MacOS', 'mangayomi')).writeAsString('new');
          }
          return ProcessResult(1, 0, '', '');
        },
        startDetached: (exe, args, {mode = ProcessStartMode.detached}) async {
          if (exe == '/bin/sh' && args.single.endsWith('apply_update.sh')) {
            swapScriptStarted = true;
            final script = await File(args.single).readAsString();
            expect(script, contains('Better Mangayomi.app'));
          }
          return _FakeProcess(0);
        },
      );

      final client = MockClient.streaming((request, _) async {
        expect(
          request.url.toString(),
          'https://codeload.github.com/yxxyun/mangayomi/tar.gz/ded4c76',
        );
        return http.StreamedResponse(
          Stream.value(utf8.encode('fake-tar-bytes')),
          200,
          contentLength: 14,
        );
      });

      final updater = DesktopSourceUpdater(
        client: client,
        desktopUpdater: desktopUpdater,
        isMacOS: true,
        isWindows: false,
        isLinux: false,
        environment: {'HOME': '/Users/tester', 'PATH': '/usr/bin:/bin'},
        fileExists: (path) => path == '/Users/tester/development/flutter/bin/flutter',
        runProcess: (exe, args, {workingDirectory}) async {
          if (exe == 'tar') {
            final destDir = args[args.indexOf('-C') + 1];
            final root = await Directory(p.join(destDir, 'mangayomi-ded4c76')).create(
              recursive: true,
            );
            await File(p.join(root.path, 'pubspec.yaml')).writeAsString(
              'name: mangayomi\nversion: 0.9.97+130\n',
            );
          }
          return ProcessResult(1, 0, '', '');
        },
        startProcess: (exe, args, {workingDirectory, environment, runInShell = false}) async {
          recordedCommands.add([exe, ...args]);
          if (args.isNotEmpty && args.first == 'build' && workingDirectory != null) {
            final builtApp = Directory(
              p.join(
                workingDirectory,
                'build',
                'macos',
                'Build',
                'Products',
                'Release',
                'mangayomi.app',
              ),
            );
            await Directory(p.join(builtApp.path, 'Contents', 'MacOS')).create(
              recursive: true,
            );
            await File(p.join(builtApp.path, 'Contents', 'MacOS', 'mangayomi'))
                .writeAsString('built');
          }
          return _FakeProcess(0);
        },
      );

      final outcome = await updater.updateToCommit(
        repo: const GitHubRepoSpec(owner: 'yxxyun', repo: 'mangayomi', branch: 'main'),
        commitSha: 'ded4c76',
        workDir: workDir,
        onProgress: (p) {
          if (stages.isEmpty || stages.last != p.stage) {
            stages.add(p.stage);
          }
        },
        onBeforeExit: (version) async => persistedVersion = version,
      );

      expect(outcome, DesktopInstallOutcome.restartingForUpdate);
      expect(stages, [
        SourceUpdateStage.downloadingSource,
        SourceUpdateStage.extractingSource,
        SourceUpdateStage.fetchingDependencies,
        SourceUpdateStage.buildingApp,
        SourceUpdateStage.installing,
      ]);
      expect(persistedVersion, '0.9.97');
      expect(swapScriptStarted, isTrue);
      expect(exited, isTrue);
      expect(recordedCommands, hasLength(2));
      expect(recordedCommands[0], [
        '/Users/tester/development/flutter/bin/flutter',
        'pub',
        'get',
      ]);
      expect(recordedCommands[1], [
        '/Users/tester/development/flutter/bin/flutter',
        'build',
        'macos',
        '--release',
        '--dart-define=GIT_COMMIT=ded4c76',
        '--dart-define=GIT_BRANCH=main',
        '--dart-define=BUILD_REPO=yxxyun/mangayomi',
      ]);
    });

    test('recovers from dev_dependencies conflict and dead git repo using local pub cache', () async {
      final pubCache = await Directory(p.join(tempDir.path, 'pub-cache')).create();
      final cachedExt = await Directory(
        p.join(pubCache.path, 'git', 'm_extension_server-95343eeb'),
      ).create(recursive: true);
      await File(p.join(cachedExt.path, 'pubspec.yaml'))
          .writeAsString('name: m_extension_server\n');

      final appsDir = await Directory(p.join(tempDir.path, 'Applications')).create();
      final currentExe = p.join(
        appsDir.path,
        'Better Mangayomi.app',
        'Contents',
        'MacOS',
        'mangayomi',
      );
      await File(currentExe).parent.create(recursive: true);
      await File(currentExe).writeAsString('old');

      var pubGetAttempts = 0;
      String? finalPubspec;

      final desktopUpdater = DesktopAppUpdater(
        executablePath: currentExe,
        currentPid: 4242,
        exitApp: () {},
        runProcess: (exe, args, {workingDirectory}) async {
          if (exe == 'ditto') {
            final dest = Directory(args[1]);
            await Directory(p.join(dest.path, 'Contents', 'MacOS')).create(recursive: true);
            await File(p.join(dest.path, 'Contents', 'MacOS', 'mangayomi')).writeAsString('new');
          }
          return ProcessResult(1, 0, '', '');
        },
        startDetached: (_, _, {mode = ProcessStartMode.detached}) async => _FakeProcess(0),
      );

      final updater = DesktopSourceUpdater(
        client: MockClient.streaming(
          (_, _) async => http.StreamedResponse(Stream.value(utf8.encode('tar')), 200),
        ),
        desktopUpdater: desktopUpdater,
        isMacOS: true,
        isWindows: false,
        isLinux: false,
        environment: {
          'HOME': '/Users/tester',
          'PUB_CACHE': pubCache.path,
          'PATH': '/usr/bin:/bin',
        },
        fileExists: (path) => path == '/Users/tester/development/flutter/bin/flutter',
        runProcess: (exe, args, {workingDirectory}) async {
          if (exe == 'tar') {
            final destDir = args[args.indexOf('-C') + 1];
            final root = await Directory(p.join(destDir, 'mangayomi-ded4c76')).create(
              recursive: true,
            );
            await File(p.join(root.path, 'pubspec.yaml')).writeAsString('''
name: mangayomi
version: 0.9.2+120
dependencies:
  flutter:
    sdk: flutter
  flutter_riverpod: ^3.1.0
  m_extension_server:
    git:
      url: https://github.com/kodjodevf/m_extension_server.git
dependency_overrides:
  html: 0.15.4
dev_dependencies:
  riverpod_generator: ^4.0.0
flutter:
  uses-material-design: true
''');
            await File(p.join(root.path, 'pubspec.lock')).writeAsString('''
packages:
  flutter_riverpod:
    source: hosted
    version: "3.1.0"
  riverpod:
    source: hosted
    version: "3.1.0"
  riverpod_annotation:
    source: hosted
    version: "4.0.0"
''');
            return ProcessResult(1, 0, '', '');
          }
          if (exe == 'git' && args.contains('ls-remote')) {
            return ProcessResult(1, 128, '', 'Repository not found');
          }
          return ProcessResult(1, 0, '', '');
        },
        startProcess: (exe, args, {workingDirectory, environment, runInShell = false}) async {
          if (args.length >= 2 && args[0] == 'pub' && args[1] == 'get') {
            pubGetAttempts++;
            final content = await File(p.join(workingDirectory!, 'pubspec.yaml')).readAsString();
            finalPubspec = content;
            if (content.contains('dev_dependencies:')) {
              return _FakeProcess(
                1,
                stderrText: 'riverpod_generator >=4.0.0 is incompatible with isar_community_generator',
              );
            }
            if (!content.contains(cachedExt.path)) {
              return _FakeProcess(
                1,
                stderrText: 'Failed to run git clone https://github.com/kodjodevf/m_extension_server.git: 404',
              );
            }
            return _FakeProcess(0);
          }
          if (args.isNotEmpty && args.first == 'build') {
            final builtApp = Directory(
              p.join(
                workingDirectory!,
                'build',
                'macos',
                'Build',
                'Products',
                'Release',
                'mangayomi.app',
              ),
            );
            await Directory(p.join(builtApp.path, 'Contents', 'MacOS')).create(recursive: true);
            await File(p.join(builtApp.path, 'Contents', 'MacOS', 'mangayomi'))
                .writeAsString('built');
          }
          return _FakeProcess(0);
        },
      );

      final outcome = await updater.updateToCommit(
        repo: const GitHubRepoSpec(owner: 'yxxyun', repo: 'mangayomi', branch: 'main'),
        commitSha: 'ded4c76',
        workDir: Directory(p.join(tempDir.path, 'work')),
        onProgress: (_) {},
      );

      expect(outcome, DesktopInstallOutcome.restartingForUpdate);
      expect(pubGetAttempts, 3);
      expect(finalPubspec, isNot(contains('dev_dependencies:')));
      expect(finalPubspec, contains('html: 0.15.4'));
      expect(finalPubspec, contains("riverpod: '3.1.0'"));
      expect(finalPubspec, contains("flutter_riverpod: '3.1.0'"));
      expect(finalPubspec, contains("riverpod_annotation: '4.0.0'"));
      expect(finalPubspec, contains(cachedExt.path));
    });

    test('uses persistent incremental git checkout and skips unchanged pub get', () async {
      final appsDir = await Directory(p.join(tempDir.path, 'Applications')).create();
      final currentExe = p.join(
        appsDir.path,
        'Better Mangayomi.app',
        'Contents',
        'MacOS',
        'mangayomi',
      );
      await File(currentExe).parent.create(recursive: true);
      await File(currentExe).writeAsString('old');

      final cacheRoot = Directory(p.join(tempDir.path, 'cache'));
      final repoDir = Directory(
        p.join(cacheRoot.path, 'repos', 'legendz69_mangayomi'),
      );
      await Directory(p.join(repoDir.path, '.git')).create(recursive: true);
      await File(p.join(repoDir.path, 'pubspec.yaml')).writeAsString(
        'name: mangayomi\nversion: 0.9.98+131\n',
      );
      await File(p.join(repoDir.path, 'pubspec.lock')).writeAsString('packages: {}\n');

      final gitCommands = <List<String>>[];
      final flutterCommands = <List<String>>[];
      Map<String, String>? buildEnv;
      var exited = false;

      final desktopUpdater = DesktopAppUpdater(
        executablePath: currentExe,
        currentPid: 4242,
        exitApp: () => exited = true,
        runProcess: (exe, args, {workingDirectory}) async {
          if (exe == 'cp' && args.first == '-cR') {
            final dest = Directory(args[2]);
            await Directory(p.join(dest.path, 'Contents', 'MacOS')).create(recursive: true);
            await File(p.join(dest.path, 'Contents', 'MacOS', 'mangayomi')).writeAsString('new');
          }
          return ProcessResult(1, 0, '', '');
        },
        startDetached: (_, _, {mode = ProcessStartMode.detached}) async => _FakeProcess(0),
      );

      final updater = DesktopSourceUpdater(
        desktopUpdater: desktopUpdater,
        useIncrementalGitCache: true,
        cacheRootDir: cacheRoot,
        isMacOS: true,
        isWindows: false,
        isLinux: false,
        environment: {'HOME': '/Users/tester', 'PATH': '/usr/bin:/bin'},
        fileExists: (path) => path == '/Users/tester/development/flutter/bin/flutter',
        runProcess: (exe, args, {workingDirectory}) async {
          if (exe == 'git') {
            gitCommands.add(args);
            if (args.first == 'cat-file') {
              return ProcessResult(1, 1, '', 'not local yet');
            }
            return ProcessResult(1, 0, 'abcdef1234567890abcdef1234567890abcdef12', '');
          }
          return ProcessResult(1, 0, '', '');
        },
        startProcess: (exe, args, {workingDirectory, environment, runInShell = false}) async {
          if (exe == 'git') {
            gitCommands.add(args);
            return _FakeProcess(0);
          }
          flutterCommands.add(args);
          if (args.length >= 2 && args[0] == 'pub' && args[1] == 'get') {
            await Directory(p.join(workingDirectory!, '.dart_tool')).create(recursive: true);
            await File(p.join(workingDirectory, '.dart_tool', 'package_config.json'))
                .writeAsString('{}');
          }
          if (args.isNotEmpty && args.first == 'build') {
            buildEnv = environment;
            final builtApp = Directory(
              p.join(
                workingDirectory!,
                'build',
                'macos',
                'Build',
                'Products',
                'Release',
                'mangayomi.app',
              ),
            );
            await Directory(p.join(builtApp.path, 'Contents', 'MacOS')).create(recursive: true);
            await File(p.join(builtApp.path, 'Contents', 'MacOS', 'mangayomi'))
                .writeAsString('built');
          }
          return _FakeProcess(0);
        },
      );

      const fullSha = 'abcdef1234567890abcdef1234567890abcdef12';
      final outcome = await updater.updateToCommit(
        repo: const GitHubRepoSpec(
          owner: 'LegendZ69',
          repo: 'mangayomi',
          branch: 'better-mangayomi',
        ),
        commitSha: fullSha,
        workDir: Directory(p.join(tempDir.path, 'work1')),
        onProgress: (_) {},
      );

      expect(outcome, DesktopInstallOutcome.restartingForUpdate);
      expect(exited, isTrue);
      expect(gitCommands.any((c) => c.contains('fetch') && c.contains(fullSha)), isTrue);
      expect(gitCommands.any((c) => c.contains('checkout') && c.contains(fullSha)), isTrue);
      expect(flutterCommands.first, ['pub', 'get', '--offline']);
      expect(buildEnv?['CARGO_TARGET_DIR'], p.join(cacheRoot.path, 'cargo_target'));

      // Second build with unchanged pubspec skips pub get completely.
      flutterCommands.clear();
      await updater.updateToCommit(
        repo: const GitHubRepoSpec(
          owner: 'LegendZ69',
          repo: 'mangayomi',
          branch: 'better-mangayomi',
        ),
        commitSha: fullSha,
        workDir: Directory(p.join(tempDir.path, 'work2')),
        onProgress: (_) {},
      );
      expect(flutterCommands.any((c) => c.first == 'pub'), isFalse);
      expect(flutterCommands.single.first, 'build');
    });
  });
}

class _FakeProcess implements Process {
  _FakeProcess(this._code, {this.stderrText = ''});

  final int _code;
  final String stderrText;

  @override
  Future<int> get exitCode async => _code;

  @override
  int get pid => 9999;

  @override
  Stream<List<int>> get stderr =>
      stderrText.isEmpty ? const Stream.empty() : Stream.value(utf8.encode(stderrText));

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}
