import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/app_update/desktop_app_updater.dart';
import 'package:mangayomi/services/app_update/github_update_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Desktop asset selection', () {
    const assets = [
      UpdateAsset('https://x/Mangayomi-v1.0-android-arm64-v8a.apk', size: 10),
      UpdateAsset('https://x/Mangayomi-v1.0-ios.ipa', size: 11),
      UpdateAsset('https://x/Mangayomi-v1.0-macos.dmg', size: 12),
      UpdateAsset('https://x/Mangayomi-v1.0-windows.exe', size: 13),
      UpdateAsset('https://x/Mangayomi-v1.0-windows.zip', size: 14),
      UpdateAsset('https://x/Mangayomi-v1.0-linux.AppImage', size: 15),
      UpdateAsset('https://x/Mangayomi-v1.0-linux.deb', size: 16),
      UpdateAsset('https://x/Mangayomi-v1.0-linux.rpm', size: 17),
      UpdateAsset('https://x/Mangayomi-v1.0-linux.zip', size: 18),
    ];

    test('picks macOS .app.tar.gz first, then DMG, ZIP, PKG', () {
      expect(
        pickMacOsAsset(const [
          UpdateAsset('https://x/Mangayomi-v1.0-macos.dmg'),
          UpdateAsset('https://x/Better_Mangayomi_0.9.96_macos.app.tar.gz'),
        ])?.kind,
        DesktopAssetKind.macOsTarGz,
      );
      expect(pickMacOsAsset(assets)?.kind, DesktopAssetKind.macOsDmg);
      expect(
        pickMacOsAsset(const [
          UpdateAsset('https://x/Mangayomi-macos.zip'),
          UpdateAsset('https://x/Mangayomi.pkg'),
        ])?.kind,
        DesktopAssetKind.macOsZip,
      );
      expect(
        pickMacOsAsset(const [UpdateAsset('https://x/Mangayomi.pkg')])?.kind,
        DesktopAssetKind.macOsPkg,
      );
    });

    test('picks Windows EXE for installer and ZIP when preferZip is true', () {
      expect(pickWindowsAsset(assets)?.kind, DesktopAssetKind.windowsExe);
      expect(
        pickWindowsAsset(assets, preferZip: true)?.kind,
        DesktopAssetKind.windowsZip,
      );
    });

    test('picks Linux asset matching installation kind', () {
      expect(
        pickLinuxAsset(assets, kind: LinuxInstallKind.appImage)?.kind,
        DesktopAssetKind.linuxAppImage,
      );
      expect(
        pickLinuxAsset(assets, kind: LinuxInstallKind.deb)?.kind,
        DesktopAssetKind.linuxDeb,
      );
      expect(
        pickLinuxAsset(assets, kind: LinuxInstallKind.rpm)?.kind,
        DesktopAssetKind.linuxRpm,
      );
      expect(
        pickLinuxAsset(assets, kind: LinuxInstallKind.portableZip)?.kind,
        DesktopAssetKind.linuxZip,
      );
    });

    test('detects macOS .app bundle from executable path', () {
      expect(
        macOsBundleForExecutable('/Applications/Mangayomi.app/Contents/MacOS/Mangayomi')?.path,
        '/Applications/Mangayomi.app',
      );
      expect(macOsBundleForExecutable('/usr/local/bin/mangayomi'), isNull);
    });

    test('hasPlatformAssets handles each OS cleanly', () {
      expect(hasPlatformAssets(assets, isMacOS: true), isTrue);
      expect(hasPlatformAssets(assets, isWindows: true), isTrue);
      expect(hasPlatformAssets(assets, isLinux: true), isTrue);
      expect(hasPlatformAssets(assets, isIOS: true), isTrue);
      expect(hasPlatformAssets(assets, isAndroid: true), isTrue);
      expect(
        hasPlatformAssets(
          const [UpdateAsset('https://x/Mangayomi-ios.ipa')],
          isMacOS: true,
        ),
        isFalse,
      );
    });
  });

  group('DesktopAppUpdater installation flows', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('desktop_updater_test');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test('macOS DMG mounts, copies .app, detaches before swap, and exits', () async {
      final appsDir = await Directory(p.join(tempDir.path, 'Applications')).create();
      final installedApp = await Directory(
        p.join(appsDir.path, 'Mangayomi.app', 'Contents', 'MacOS'),
      ).create(recursive: true);
      final exeFile = File(p.join(installedApp.path, 'Mangayomi'))..writeAsStringSync('old');
      final dmgFile = File(p.join(tempDir.path, 'Mangayomi.dmg'))..writeAsStringSync('dmg');
      final workDir = await Directory(p.join(tempDir.path, 'work')).create();

      final calls = <String>[];
      var beforeExitCalled = false;
      var exited = false;

      final updater = DesktopAppUpdater(
        executablePath: exeFile.path,
        currentPid: 4242,
        runProcess: (exe, args, {workingDirectory}) async {
          calls.add('$exe ${args.join(' ')}');
          if (exe == 'hdiutil' && args.first == 'attach') {
            final mountPoint = args.last;
            await Directory(p.join(mountPoint, 'Mangayomi.app', 'Contents', 'MacOS'))
                .create(recursive: true);
          } else if (exe == 'ditto') {
            final dest = args[1];
            final destMacOs = Directory(p.join(dest, 'Contents', 'MacOS'));
            await destMacOs.create(recursive: true);
            await File(p.join(destMacOs.path, 'Mangayomi')).writeAsString('new');
          }
          return ProcessResult(0, 0, '', '');
        },
        startDetached: (exe, args, {mode = ProcessStartMode.detached}) async {
          calls.add('detached:$exe ${args.join(' ')}');
          expect(beforeExitCalled, isTrue);
          return _FakeProcess();
        },
        exitApp: () => exited = true,
      );

      final outcome = await updater.install(
        downloadedFile: dmgFile,
        selection: const DesktopAssetSelection(
          asset: UpdateAsset('https://x/Mangayomi.dmg'),
          kind: DesktopAssetKind.macOsDmg,
          replacesAndRestarts: true,
        ),
        workDir: workDir,
        onBeforeExit: () async => beforeExitCalled = true,
      );

      expect(outcome, DesktopInstallOutcome.restartingForUpdate);
      expect(exited, isTrue);
      expect(
        calls.indexWhere((c) => c.startsWith('hdiutil detach')),
        lessThan(calls.indexWhere((c) => c.startsWith('detached:/bin/sh'))),
      );
      final script = File(p.join(workDir.path, 'apply_update.sh')).readAsStringSync();
      expect(script, contains('kill -0 4242'));
      expect(script, contains('open -n'));
    });

    test('macOS DMG opens externally when app is not inside a .app bundle', () async {
      final dmgFile = File(p.join(tempDir.path, 'Mangayomi.dmg'))..writeAsStringSync('dmg');
      final workDir = await Directory(p.join(tempDir.path, 'work')).create();
      final calls = <String>[];

      final updater = DesktopAppUpdater(
        executablePath: '/usr/local/bin/mangayomi',
        runProcess: (exe, args, {workingDirectory}) async {
          calls.add('$exe ${args.join(' ')}');
          return ProcessResult(0, 0, '', '');
        },
      );

      final outcome = await updater.install(
        downloadedFile: dmgFile,
        selection: const DesktopAssetSelection(
          asset: UpdateAsset('https://x/Mangayomi.dmg'),
          kind: DesktopAssetKind.macOsDmg,
          replacesAndRestarts: true,
        ),
        workDir: workDir,
      );

      expect(outcome, DesktopInstallOutcome.openedExternalInstaller);
      expect(calls, ['open ${dmgFile.path}']);
    });

    test('macOS .app.tar.gz extracts natively via tar and atomically swaps + exits', () async {
      final appsDir = await Directory(p.join(tempDir.path, 'Applications')).create();
      final installedApp = await Directory(
        p.join(appsDir.path, 'Better Mangayomi.app', 'Contents', 'MacOS'),
      ).create(recursive: true);
      final exeFile = File(p.join(installedApp.path, 'mangayomi'))..writeAsStringSync('old');
      final tarFile = File(p.join(tempDir.path, 'Better_Mangayomi_macos.app.tar.gz'))
        ..writeAsStringSync('tgz');
      final workDir = await Directory(p.join(tempDir.path, 'work')).create();

      final calls = <String>[];
      var exited = false;
      final updater = DesktopAppUpdater(
        executablePath: exeFile.path,
        currentPid: 5151,
        runProcess: (exe, args, {workingDirectory}) async {
          calls.add('$exe ${args.join(' ')}');
          if (exe == 'tar') {
            final dest = args[args.indexOf('-C') + 1];
            final appMacOs = Directory(
              p.join(dest, 'Better Mangayomi.app', 'Contents', 'MacOS'),
            );
            await appMacOs.create(recursive: true);
            await File(p.join(appMacOs.path, 'mangayomi')).writeAsString('new');
          }
          return ProcessResult(0, 0, '', '');
        },
        startDetached: (exe, args, {mode = ProcessStartMode.detached}) async {
          calls.add('detached:$exe ${args.join(' ')}');
          return _FakeProcess();
        },
        exitApp: () => exited = true,
      );

      final outcome = await updater.install(
        downloadedFile: tarFile,
        selection: const DesktopAssetSelection(
          asset: UpdateAsset('https://x/Better_Mangayomi_macos.app.tar.gz'),
          kind: DesktopAssetKind.macOsTarGz,
          replacesAndRestarts: true,
        ),
        workDir: workDir,
      );

      expect(outcome, DesktopInstallOutcome.restartingForUpdate);
      expect(exited, isTrue);
      expect(calls.any((c) => c.startsWith('tar -xzf ')), isTrue);
      final script = File(p.join(workDir.path, 'apply_update.sh')).readAsStringSync();
      expect(script, contains('renamex_np'));
      expect(script, contains('kill -0 5151'));
    });

    test('Windows ZIP extracts safely (blocking Zip Slip) and runs PowerShell swap', () async {
      final appDir = await Directory(p.join(tempDir.path, 'winapp')).create();
      final exeFile = File(p.join(appDir.path, 'mangayomi.exe'))..writeAsStringSync('old');
      final workDir = await Directory(p.join(tempDir.path, 'work')).create();

      final archive = Archive()
        ..addFile(ArchiveFile('Mangayomi/mangayomi.exe', 3, utf8.encode('new')))
        ..addFile(ArchiveFile('../../evil.txt', 4, utf8.encode('evil')));
      final zipFile = File(p.join(workDir.path, 'update.zip'))
        ..writeAsBytesSync(ZipEncoder().encode(archive));

      final detached = <(String, List<String>)>[];
      var exited = false;

      final updater = DesktopAppUpdater(
        executablePath: exeFile.path,
        currentPid: 999,
        startDetached: (exe, args, {mode = ProcessStartMode.detached}) async {
          detached.add((exe, args));
          return _FakeProcess();
        },
        exitApp: () => exited = true,
      );

      final outcome = await updater.install(
        downloadedFile: zipFile,
        selection: const DesktopAssetSelection(
          asset: UpdateAsset('https://x/Mangayomi-windows.zip'),
          kind: DesktopAssetKind.windowsZip,
          replacesAndRestarts: true,
        ),
        workDir: workDir,
      );

      expect(outcome, DesktopInstallOutcome.restartingForUpdate);
      expect(exited, isTrue);
      expect(File(p.join(workDir.path, 'evil.txt')).existsSync(), isFalse);
      expect(File(p.join(tempDir.path, 'evil.txt')).existsSync(), isFalse);
      expect(detached.single.$1, 'powershell');
      final psScript = File(p.join(workDir.path, 'apply_update.ps1')).readAsStringSync();
      expect(psScript, contains('Get-Process -Id 999'));
      expect(psScript, contains('Start-Process'));
    });

    test('Linux AppImage swaps APPIMAGE file and restarts', () async {
      final appImage = File(p.join(tempDir.path, 'Mangayomi.AppImage'))..writeAsStringSync('old');
      final workDir = await Directory(p.join(tempDir.path, 'work')).create();
      final staged = File(p.join(workDir.path, 'new.AppImage'))..writeAsStringSync('new');
      final detached = <String>[];
      var exited = false;

      final updater = DesktopAppUpdater(
        executablePath: '/tmp/.mount_abc/usr/bin/mangayomi',
        environment: {'APPIMAGE': appImage.path},
        currentPid: 777,
        runProcess: (exe, args, {workingDirectory}) async => ProcessResult(0, 0, '', ''),
        startDetached: (exe, args, {mode = ProcessStartMode.detached}) async {
          detached.add('$exe ${args.join(' ')}');
          return _FakeProcess();
        },
        exitApp: () => exited = true,
      );

      final outcome = await updater.install(
        downloadedFile: staged,
        selection: const DesktopAssetSelection(
          asset: UpdateAsset('https://x/Mangayomi-linux.AppImage'),
          kind: DesktopAssetKind.linuxAppImage,
          replacesAndRestarts: true,
        ),
        workDir: workDir,
      );

      expect(outcome, DesktopInstallOutcome.restartingForUpdate);
      expect(exited, isTrue);
      expect(detached.single, contains('apply_update.sh'));
      final sh = File(p.join(workDir.path, 'apply_update.sh')).readAsStringSync();
      expect(sh, contains('kill -0 777'));
      expect(sh, contains(appImage.path));
    });

    test('Linux DEB tries pkexec dpkg and falls back to xdg-open', () async {
      final deb = File(p.join(tempDir.path, 'mangayomi.deb'))..writeAsStringSync('deb');
      final workDir = await Directory(p.join(tempDir.path, 'work')).create();
      final calls = <String>[];

      final updater = DesktopAppUpdater(
        runProcess: (exe, args, {workingDirectory}) async {
          calls.add('$exe ${args.join(' ')}');
          if (exe == 'pkexec') return ProcessResult(0, 127, '', 'no pkexec');
          return ProcessResult(0, 0, '', '');
        },
      );

      final outcome = await updater.install(
        downloadedFile: deb,
        selection: const DesktopAssetSelection(
          asset: UpdateAsset('https://x/mangayomi.deb'),
          kind: DesktopAssetKind.linuxDeb,
          replacesAndRestarts: false,
        ),
        workDir: workDir,
      );

      expect(outcome, DesktopInstallOutcome.openedExternalInstaller);
      expect(calls, ['pkexec dpkg -i ${deb.path}', 'xdg-open ${deb.path}']);
    });
  });
}

class _FakeProcess implements Process {
  @override
  Future<int> get exitCode => Future.value(0);

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;

  @override
  int get pid => 1;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => const Stream.empty();
}
