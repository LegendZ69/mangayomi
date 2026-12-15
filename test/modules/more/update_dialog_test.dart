import 'dart:async';
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/more/about/providers/check_for_update.dart';
import 'package:mangayomi/modules/more/about/providers/download_file_screen.dart';
import 'package:mangayomi/modules/more/about/providers/release_notes.dart';
import 'package:shiori/shiori.dart';

const _apk = UpdateAsset(
  'https://example.org/Mangayomi-v0.7.0-android-arm64-v8a.apk',
  size: 55066029,
);

void main() {
  Future<void> pump(
    WidgetTester tester,
    String notes, {
    String version = '0.7.0',
    List<String>? androidAbis,
    List<UpdateAsset> assets = const [],
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: DownloadFileScreen(
              currentVersion: '0.6.0',
              androidAbis: androidAbis,
              updateAvailable: UpdateInfo(
                version: version,
                notes: notes,
                pageUrl: 'https://example.org',
                assets: assets,
                publishedAt: DateTime(2026, 10, 12),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(DownloadFileScreen)))!;

  testWidgets('names the version installed and the new one', (tester) async {
    await pump(tester, '- Faster library\n\n**Full Changelog**: v0.6...v0.7');

    expect(find.byType(ShioriDialog), findsOneWidget);
    expect(find.text(l10n(tester).update_installed_version), findsOneWidget);
    expect(find.text('v0.6.0'), findsOneWidget);
    expect(find.text(l10n(tester).update_new_version), findsOneWidget);
    expect(find.text('v0.7.0'), findsOneWidget);
    expect(find.textContaining('Oct 12, 2026'), findsOneWidget);
    expect(find.text('Faster library', findRichText: true), findsOneWidget);
    // The link to the full changelog is dropped from the notes.
    expect(find.textContaining('Full Changelog'), findsNothing);
  });

  testWidgets('marks a pre-release', (tester) async {
    await pump(tester, '', version: '1.0.0-beta.1');
    expect(find.text(l10n(tester).update_pre_release), findsOneWidget);
  });

  testWidgets('a final version is not marked as a pre-release', (tester) async {
    await pump(tester, '');
    expect(find.text(l10n(tester).update_pre_release), findsNothing);
  });

  testWidgets('says so when a release has no notes', (tester) async {
    await pump(tester, '');
    expect(find.text(l10n(tester).update_no_notes), findsOneWidget);
  });

  testWidgets('says the browser opens when it cannot install', (tester) async {
    await pump(tester, '');
    expect(find.text(l10n(tester).update_hint_browser), findsOneWidget);
    expect(find.text(l10n(tester).open_in_browser), findsOneWidget);
    expect(find.text(l10n(tester).update_later), findsOneWidget);
  });

  testWidgets('says what an install costs and how it goes', (tester) async {
    await pump(tester, '', androidAbis: ['arm64-v8a'], assets: [_apk]);
    expect(find.text(l10n(tester).update_hint_install), findsOneWidget);
    expect(find.text(l10n(tester).download), findsOneWidget);
    expect(find.textContaining('· 53 MB'), findsOneWidget);
  });

  testWidgets('back does not stop a running download', (tester) async {
    // The storage permission never answers: the download stays running.
    const permissions = MethodChannel(
      'flutter.baseflow.com/permissions/methods',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      permissions,
      (_) => Completer<Object?>().future,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(permissions, null));

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (_) => const DownloadFileScreen(
                  currentVersion: '0.6.0',
                  androidAbis: ['arm64-v8a'],
                  updateAvailable: UpdateInfo(
                    version: '0.7.0',
                    notes: '',
                    pageUrl: 'https://example.org',
                    assets: [_apk],
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n(tester).download));
    await tester.pump();
    expect(find.text(l10n(tester).update_downloading), findsOneWidget);

    // The bar runs on its own, so the frames are pumped rather than settled.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(DownloadFileScreen), findsOneWidget);

    // Cancel still closes it.
    await tester.tap(find.text(l10n(tester).cancel));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(DownloadFileScreen), findsNothing);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('opens in $locale', (tester) async {
      await pump(tester, '* fix: a thing', locale: locale);
      expect(find.byType(ShioriDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, size) in [
    ('a phone', const Size(360, 640)),
    ('a phone on its side', const Size(640, 360)),
  ]) {
    testWidgets('fits $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester, List.filled(40, '- A change').join('\n'));
      expect(tester.takeException(), isNull);
    });
  }

  group('picks the APK', () {
    const tvApk = UpdateAsset('https://x/M-android-tv-arm64-v8a.apk');
    const armApk = UpdateAsset('https://x/M-android-armeabi-v7a.apk');
    const ipa = UpdateAsset('https://x/M-ios.ipa');

    test('for the first ABI the device supports', () {
      final apk = pickApk(
        [ipa, tvApk, armApk, _apk],
        ['arm64-v8a', 'armeabi-v7a'],
        tv: false,
      );
      expect(apk, _apk);
    });

    test('for a TV', () {
      expect(pickApk([_apk, tvApk], ['arm64-v8a'], tv: true), tvApk);
    });

    test('there is none in a release without any', () {
      expect(pickApk([ipa], ['arm64-v8a'], tv: false), isNull);
    });
  });

  group('release notes', () {
    test('generated from pull requests are sorted for the reader', () {
      final sections = parseReleaseNotes('''
## What's Changed
* fix(reader): restore double-tap zoom by @a in https://github.com/x/y/pull/1
* feat(ui): add a speed selector by @b in https://github.com/x/y/pull/2
* chore: await dropped writes by @a in https://github.com/x/y/pull/3
* ci: run the tests by @a in https://github.com/x/y/pull/4
* Add a protected proxy by @c in https://github.com/x/y/pull/5
* Bump http by @bot in https://github.com/x/y/pull/6

## New Contributors
* @c made their first contribution in https://github.com/x/y/pull/5

**Full Changelog**: https://github.com/x/y/compare/a...b
''');

      expect(sections.map((section) => section.group), [
        ReleaseNotesGroup.features,
        ReleaseNotesGroup.fixes,
        ReleaseNotesGroup.other,
      ]);
      expect(sections.map((section) => section.notes.single.text), [
        '**UI**: Add a speed selector',
        '**Reader**: Restore double-tap zoom',
        'Add a protected proxy',
      ]);
    });

    test('written by hand keep their headings and order', () {
      final sections = parseReleaseNotes('''
## What's Changed

## Reader
* **Double page** (#1008):
  * Switches by [orientation](https://x.y).
Thanks to all.

## Player
- Faster `start`
''');

      expect(sections.map((section) => section.title), ['Reader', 'Player']);
      expect(sections.first.notes.map((note) => note.text), [
        '**Double page**:',
        'Switches by orientation.',
        'Thanks to all.',
      ]);
      expect(sections.first.notes[1].indent, 1);
      expect(sections.first.notes[2].isBullet, isFalse);
      expect(sections.last.notes.single.text, 'Faster start');
    });

    test('with only commits of no interest are empty', () {
      expect(parseReleaseNotes('* chore: tidy\n* ci: build'), isEmpty);
    });
  });

  testWidgets('desktop release downloads and installs via DesktopAppUpdater', (
    tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('desktop_dialog_test');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    const dmgAsset = UpdateAsset(
      'https://example.org/Mangayomi-v0.7.0-macos.dmg',
      size: 1024,
      name: 'Mangayomi-v0.7.0-macos.dmg',
    );
    final payload = List<int>.filled(1024, 7);
    final client = MockClient.streaming((req, _) async {
      if (req.method == 'HEAD') {
        return http.StreamedResponse(const Stream.empty(), 404);
      }
      return http.StreamedResponse(
        Stream.value(payload),
        200,
        contentLength: payload.length,
      );
    });

    var installedCalled = false;
    final fakeUpdater = _FakeDesktopUpdater(
      onInstall: () => installedCalled = true,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => DownloadFileScreen(
                    currentVersion: '0.6.0',
                    client: client,
                    downloadDirectory: tempDir,
                    desktopUpdater: fakeUpdater,
                    desktopAsset: const DesktopAssetSelection(
                      asset: dmgAsset,
                      kind: DesktopAssetKind.macOsDmg,
                      replacesAndRestarts: true,
                    ),
                    updateAvailable: const UpdateInfo(
                      version: '0.7.0',
                      notes: '- Desktop self update',
                      pageUrl: 'https://example.org',
                      assets: [dmgAsset],
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text(l10n(tester).update_hint_install_desktop), findsOneWidget);
    await tester.tap(find.text(l10n(tester).download));
    await tester.pump();
    for (var i = 0; i < 100 && !installedCalled; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    expect(installedCalled, isTrue);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('commit update dialog shows commit diff and release install shortcut', (
    tester,
  ) async {
    const commitUpdate = UpdateInfo(
      version: '0.9.96',
      notes: '',
      pageUrl: 'https://github.com/LegendZ69/mangayomi/compare/1111111...2222222',
      compareUrl: 'https://github.com/LegendZ69/mangayomi/compare/1111111...2222222',
      currentCommitSha: '1111111111111111111111111111111111111111',
      commitSha: '2222222222222222222222222222222222222222',
      repository: 'LegendZ69/mangayomi',
      branch: 'better-mangayomi',
      commitsAhead: 2,
      isCommitUpdate: true,
      commits: [
        CommitInfo(
          sha: '2222222222222222222222222222222222222222',
          message: 'Add in-app desktop updater',
          authorName: 'LegendZ69',
          url: 'https://github.com/LegendZ69/mangayomi/commit/2222222',
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: DownloadFileScreen(
              currentVersion: '0.9.96',
              updateAvailable: commitUpdate,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1111111'), findsOneWidget);
    expect(find.text('2222222'), findsOneWidget);
    expect(find.text('Add in-app desktop updater'), findsOneWidget);
    expect(find.text(l10n(tester).update_commits_ahead(2)), findsOneWidget);
    expect(find.text(l10n(tester).update_view_changes), findsOneWidget);
    expect(find.text(l10n(tester).update_dismiss_commit), findsOneWidget);
  });

  testWidgets('commit update dialog offers in-app Update button without opening GitHub', (
    tester,
  ) async {
    final workDir = Directory.systemTemp.createTempSync('commit_dialog_test');
    addTearDown(() {
      if (workDir.existsSync()) workDir.deleteSync(recursive: true);
    });
    String? updatedSha;
    String? updatedRepo;

    const commitUpdate = UpdateInfo(
      version: '0.9.96',
      notes: '',
      pageUrl: 'https://github.com/yxxyun/mangayomi/compare/1111111...2222222',
      compareUrl: 'https://github.com/yxxyun/mangayomi/compare/1111111...2222222',
      currentCommitSha: '1111111111111111111111111111111111111111',
      commitSha: '2222222222222222222222222222222222222222',
      repository: 'yxxyun/mangayomi',
      branch: 'main',
      commitsAhead: 1,
      isCommitUpdate: true,
      commits: [
        CommitInfo(
          sha: '2222222222222222222222222222222222222222',
          message: 'Upstream fix',
          authorName: 'yxxyun',
          url: 'https://github.com/yxxyun/mangayomi/commit/2222222',
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: BotToastInit(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => DownloadFileScreen(
                    currentVersion: '0.9.96',
                    downloadDirectory: workDir,
                    updateAvailable: commitUpdate,
                    sourceUpdater: _FakeSourceUpdater(
                      onUpdate: (repo, sha) {
                        updatedRepo = repo.slug;
                        updatedSha = sha;
                      },
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text(l10n(tester).version_history_update), findsOneWidget);
    expect(find.text(l10n(tester).update_view_changes), findsOneWidget);
    expect(find.text(l10n(tester).update_commit_hint_in_app), findsOneWidget);

    await tester.tap(find.text(l10n(tester).version_history_update));
    await tester.pump();
    for (var i = 0; i < 100 && updatedSha == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    expect(updatedRepo, 'yxxyun/mangayomi');
    expect(updatedSha, '2222222222222222222222222222222222222222');
    await tester.pumpAndSettle();
  });
}

class _FakeSourceUpdater extends DesktopSourceUpdater {
  _FakeSourceUpdater({required this.onUpdate});

  final void Function(GitHubRepoSpec repo, String commitSha) onUpdate;

  @override
  Future<DesktopInstallOutcome> updateToCommit({
    required GitHubRepoSpec repo,
    required String commitSha,
    required Directory workDir,
    required void Function(SourceUpdateProgress progress) onProgress,
    Future<void> Function(String? builtVersion)? onBeforeExit,
  }) async {
    onProgress(
      const SourceUpdateProgress(stage: SourceUpdateStage.downloadingSource),
    );
    onProgress(
      const SourceUpdateProgress(stage: SourceUpdateStage.buildingApp),
    );
    onProgress(
      const SourceUpdateProgress(stage: SourceUpdateStage.installing),
    );
    await onBeforeExit?.call('0.9.97');
    onUpdate(repo, commitSha);
    return DesktopInstallOutcome.restartingForUpdate;
  }
}

class _FakeDesktopUpdater extends DesktopAppUpdater {
  _FakeDesktopUpdater({required this.onInstall});

  final VoidCallback onInstall;

  @override
  Future<DesktopInstallOutcome> install({
    required File downloadedFile,
    required DesktopAssetSelection selection,
    required Directory workDir,
    Future<void> Function()? onBeforeExit,
  }) async {
    await onBeforeExit?.call();
    onInstall();
    return DesktopInstallOutcome.restartingForUpdate;
  }
}
