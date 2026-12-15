import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/crash_report_issue.dart';
import 'package:path/path.dart' as p;

void main() {
  group('redaction', () {
    // The reason a report can be sent at all: it must not carry what the
    // reader was reading, or where on their disk they keep it.
    test('a url keeps its host and loses everything after it', () {
      expect(
        redact('Failed to load https://example.test/manga/one-piece/ch-1.jpg'),
        'Failed to load https://example.test/...',
      );
    });

    test(
      'a home directory becomes a tilde, taking the account name with it',
      () {
        expect(
          redact('FileSystemException: /Users/somebody/Mangayomi/logs.txt'),
          contains('~/Mangayomi/logs.txt'),
        );
        expect(
          redact(r'at C:\Users\somebody\AppData\file.dart'),
          isNot(contains('somebody')),
        );
      },
    );

    test('a downloaded file keeps where it was, not what it was', () {
      // As dart:io and the downloader word them: the series and the chapter
      // are folders and file names below the app's own folders.
      final samples = {
        "FileSystemException: Cannot delete file, path = '/Users/a/Documents/"
                "Mangayomi/downloads/Manga/Src (EN)/JoJo's Bizarre Adventure/"
                "Chapter 1.cbz' (OS Error: Permission denied, errno = 13)":
            "path = '~/Documents/Mangayomi/downloads/Manga/.../*.cbz' (OS "
            'Error: Permission denied, errno = 13)',
        'DownloadPoolException: Failed to process file: /storage/emulated/0/'
                'Mangayomi/downloads/Manga/Src (EN)/One Piece/Chapter 1/0012':
            'file: /storage/emulated/0/Mangayomi/downloads/Manga/...',
        // Unquoted, with an apostrophe and a chapter of several words.
        "DownloadPoolException: Failed to process file: /storage/emulated/0/"
                "Mangayomi/downloads/Manga/Src (EN)/JoJo's Bizarre Adventure/"
                'Chapter 12 The Reunion/0012 (ClientException: closed, '
                'uri=https://host.test/a/b)':
            'file: /storage/emulated/0/Mangayomi/downloads/Manga/... '
            '(ClientException: closed, uri=https://host.test/...)',
        'PathNotFoundException: /var/mobile/Containers/Data/Application/'
                '4F1C-UUID/Documents/downloads/Anime/Src (EN)/One Piece/'
                'Episode 1.mp4 (OS Error)':
            '/var/mobile/Containers/Data/Application/.../Documents/downloads/'
            'Anime/.../*.mp4 (OS Error)',
        r"path = 'D:\Comics\One Piece\Chapter 1.cbz'": r"path = 'D:\...\*.cbz'",
      };
      for (final MapEntry(key: error, value: kept) in samples.entries) {
        final out = redact(error);
        for (final name in [
          'One',
          'Piece',
          'JoJo',
          'Bizarre',
          'Chapter',
          'Reunion',
          'Episode',
        ]) {
          expect(out, isNot(contains(name)), reason: out);
        }
        expect(out, contains(kept));
      }
    });

    test('code, routes and plain words are not taken for paths', () {
      for (final text in [
        '#0 main (package:mangayomi/main.dart:12:5)',
        'GoException: no routes for location: /library',
        'Read 1/2 pages, and/or more',
      ]) {
        expect(redact(text), text);
      }
    });

    test('a url loses the user and password before its host', () {
      final out = redact('Failed to load https://u:secret@example.test/x.jpg');
      expect(out, isNot(contains('secret')));
      expect(out, contains('https://example.test/...'));
    });

    test('anything credential-shaped is removed, not just masked in part', () {
      final out = redact(
        '{cookie: cf_clearance=abc123, authorization: Bearer x}',
      );
      expect(out, isNot(contains('abc123')));
      expect(out, isNot(contains('Bearer')));
      expect(out, contains('<removed>'));
    });

    test('an ordinary message is left alone', () {
      expect(
        redact('RangeError: index out of range'),
        'RangeError: index out of range',
      );
    });
  });

  group('likely cause', () {
    test('names the ones worth naming', () {
      expect(
        describeLikelyCause('SocketException: Failed host lookup'),
        contains('network'),
      );
      expect(
        describeLikelyCause(
          'IsarError: Cannot perform this operation from within an active transaction',
        ),
        contains('database write'),
      );
      expect(
        describeLikelyCause('UnimplementedError: Sharing files not supported'),
        contains('not implemented'),
      );
    });

    group('an image from the extension server', () {
      // As the image loader writes them, after redaction kept the host.
      const unknown =
          'Bad state: Failed to load https://127.0.0.1:53211/... Cause: HTTP '
          '404 from the extension server: Image not found';
      const upstream =
          'Bad state: Failed to load https://127.0.0.1:53211/... Cause: HTTP '
          '500 from the extension server: Extension image request to '
          'cdn.example failed with HTTP 403';
      const unreachable =
          'Bad state: Failed to load https://127.0.0.1:53211/... Cause: no '
          'answer from the extension server (SocketException: Connection '
          'refused)';

      test('names the server, not the network or the headers', () {
        expect(describeLikelyCause(unknown), contains('restarted'));
        expect(describeLikelyCause(upstream), contains("source's answer"));
        expect(describeLikelyCause(unreachable), contains('not running'));
        expect(
          describeLikelyCause(
            'Bad state: Failed to load https://127.0.0.1:59185/...',
          ),
          contains('local extension server'),
        );
      });

      test('is still an expected failure, not a bug', () {
        for (final error in [unknown, upstream, unreachable]) {
          expect(isExpectedFailure(error), isTrue, reason: error);
        }
      });
    });

    test('stays quiet rather than guessing at something it does not know', () {
      expect(
        describeLikelyCause('Something entirely novel went wrong'),
        isNull,
      );
    });
  });

  group('the kept reports', () {
    late Directory directory;

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('crash_reports');
      CrashReports.resetForTest();
      await CrashReports.init(directory);
    });

    tearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    File file() => File(p.join(directory.path, 'crash_reports.json'));

    test('a recorded error survives a restart', () async {
      CrashReports.screen = '/mangaDetail';
      CrashReports.record(
        source: 'FlutterError',
        error: StateError('boom'),
        stack: StackTrace.fromString('#0 somewhere'),
      );

      await CrashReports.init(directory); // as if the app started again

      expect(CrashReports.reports, hasLength(1));
      expect(CrashReports.latest!.error, contains('boom'));
      expect(CrashReports.latest!.screen, '/mangaDetail');
    });

    test(
      'the file is capped rather than grown for the life of the install',
      () async {
        for (var i = 0; i < 30; i++) {
          CrashReports.record(source: 'test', error: 'error $i');
        }

        expect(CrashReports.reports, hasLength(10));
        expect(CrashReports.reports.first.error, 'error 20');
        final stored = jsonDecode(file().readAsStringSync()) as Map;
        expect(stored['reports'], hasLength(10));
      },
    );

    test('identical errors are folded into one useful entry', () async {
      for (var i = 0; i < 3; i++) {
        CrashReports.record(
          source: 'FlutterError',
          error: 'Bad state: Failed to load https://example.test/image.jpg',
          screen: '/browse',
        );
      }

      expect(CrashReports.reports, hasLength(1));
      expect(CrashReports.latest!.occurrences, 3);
      await Future<void>.delayed(CrashReports.flushDelay * 2);
      final stored = jsonDecode(file().readAsStringSync()) as Map;
      expect((stored['reports'] as List).single['occurrences'], 3);
    });

    test(
      'loopback extension-server errors across ephemeral ports fold into one entry',
      () {
        CrashReports.record(
          source: 'FlutterError',
          error: 'Bad state: Failed to load http://127.0.0.1:59185/image/a',
          screen: '/MangaLibrary',
        );
        CrashReports.record(
          source: 'FlutterError',
          error: 'Bad state: Failed to load http://127.0.0.1:51546/image/b',
          screen: '/MangaLibrary',
        );

        expect(CrashReports.reports, hasLength(1));
        expect(CrashReports.latest!.occurrences, 2);
      },
    );

    test('recent-failure cooldown memos are not recorded as new errors', () {
      CrashReports.record(
        source: 'FlutterError',
        error: StateError(
          'Failed to load http://127.0.0.1:59185/image/a recently; not retried yet.',
        ),
        screen: '/MangaLibrary',
      );
      expect(CrashReports.reports, isEmpty);
    });

    test(
      'a storm of expected failures is written once, not per failure',
      () async {
        // Each write is synchronous and flushed, on the UI thread: a chapter
        // whose every page fails used to pay for one per page.
        for (var i = 0; i < 200; i++) {
          CrashReports.record(
            source: 'FlutterError',
            error: 'Bad state: Failed to load https://example.test/image.jpg',
          );
        }
        expect(file().existsSync(), false, reason: 'nothing written yet');

        await Future<void>.delayed(CrashReports.flushDelay * 2);

        final stored = jsonDecode(file().readAsStringSync()) as Map;
        expect((stored['reports'] as List).single['occurrences'], 200);
      },
    );

    test('an app failure is written at once', () {
      CrashReports.record(
        source: 'FlutterError',
        error: 'Bad state: Failed to load https://example.test/image.jpg',
      );
      CrashReports.record(source: 'FlutterError', error: 'Null check operator');

      // The process may not live to write it later; the expected failure
      // waiting before it goes along.
      final stored = jsonDecode(file().readAsStringSync()) as Map;
      expect(stored['reports'], hasLength(2));
    });

    testWidgets('nothing waits to be written before there is a file', (
      tester,
    ) async {
      // A widget test never calls init: a write left waiting would be a
      // timer still pending when it ends, failing every such test that
      // records an expected failure.
      CrashReports.resetForTest();
      CrashReports.record(
        source: 'FlutterError',
        error: 'Bad state: Failed to load https://example.test/image.jpg',
      );
      expect(CrashReports.reports, hasLength(1));
    });

    test('the same generic message on different screens stays separate', () {
      CrashReports.record(
        source: 'FlutterError',
        error: 'Null check operator used on a null value',
        screen: '/library',
      );
      CrashReports.record(
        source: 'FlutterError',
        error: 'Null check operator used on a null value',
        screen: '/extensionServer',
      );

      expect(CrashReports.reports, hasLength(2));
    });

    test('an error is offered once, then stays quiet', () {
      CrashReports.record(source: 'test', error: 'once');

      expect(CrashReports.hasUnseen, true);
      CrashReports.markSeen();
      expect(CrashReports.hasUnseen, false);

      CrashReports.record(source: 'test', error: 'again');
      expect(CrashReports.hasUnseen, true, reason: 'a new one is new');
    });

    test('a corrupt file loses the history rather than the launch', () async {
      file().writeAsStringSync('not json at all');

      await CrashReports.init(directory);

      expect(CrashReports.reports, isEmpty);
    });

    test('recording before storage is ready is not lost', () async {
      // The handlers are installed before the storage directory is resolved,
      // so a startup error arrives before init has anywhere to put it.
      CrashReports.resetForTest();
      final fresh = Directory.systemTemp.createTempSync('crash_early');
      addTearDown(() => fresh.deleteSync(recursive: true));

      CrashReports.record(source: 'startup', error: 'DB init failed');
      await CrashReports.init(fresh);

      expect(
        CrashReports.reports.map((e) => e.error),
        contains('DB init failed'),
      );
      expect(File(p.join(fresh.path, 'crash_reports.json')).existsSync(), true);
      expect(CrashReports.hasUnseen, true, reason: 'it is still to be shown');
    });

    test('a folder nothing has created yet is created', () async {
      CrashReports.resetForTest();
      final missing = Directory(p.join(directory.path, 'not', 'yet'));
      await CrashReports.init(missing);

      CrashReports.record(source: 'test', error: 'Null check operator');

      expect(
        File(p.join(missing.path, 'crash_reports.json')).existsSync(),
        true,
      );
    });

    test('the history an earlier build kept elsewhere is read', () async {
      CrashReports.record(source: 'test', error: 'from before');
      CrashReports.markReported(CrashReports.latest!);
      CrashReports.resetForTest();
      final moved = Directory(p.join(directory.path, 'diagnostics'));

      await CrashReports.init(moved, legacyDirectory: directory);

      expect(CrashReports.latest?.error, 'from before');
      expect(CrashReports.wasReported(CrashReports.latest!), true);
      expect(file().existsSync(), true, reason: 'the old file is left');
    });

    test(
      'an error while the history is read neither erases nor triples it',
      () async {
        CrashReports.record(source: 'test', error: 'from before');
        CrashReports.markReported(CrashReports.latest!);
        CrashReports.resetForTest();

        final loading = CrashReports.init(directory); // not awaited, as in main
        CrashReports.record(source: 'test', error: 'Null check operator');
        await loading;

        expect(CrashReports.reports.map((e) => e.error), [
          'from before',
          'Null check operator',
        ]);
        expect(CrashReports.latest!.occurrences, 1);
        expect(CrashReports.wasReported(CrashReports.reports.first), true);
        final stored = jsonDecode(file().readAsStringSync()) as Map;
        expect(stored['reports'], hasLength(2));
      },
    );
  });

  group('an expected failure', () {
    setUp(CrashReports.resetForTest);
    tearDown(CrashReports.resetForTest);

    test('is recognised from what the app actually reports', () {
      // Captured from #915 and #916, both filed as bugs through the reporter.
      expect(
        isExpectedFailure('Bad state: Failed to load https://manhwaz.com/...'),
        true,
      );
      expect(
        isExpectedFailure(
          'Bad state: Failed to load https://cdn.jsdelivr.net/...',
        ),
        true,
      );
      expect(
        isExpectedFailure("SocketException: Failed host lookup: 'x.test'"),
        true,
      );
      expect(
        isExpectedFailure('No such host is known (mangapill.comhttps)'),
        true,
      );
      expect(
        isExpectedFailure('Bad state: Failed to load data:image/gif;base64,x'),
        true,
      );
    });

    test(
      'source challenges and HTTP responses stay out of the app tracker',
      () {
        expect(isExpectedFailure('Cloudflare challenge did not pass'), true);
        expect(isExpectedFailure('Request failed\nstatusCode: 403'), true);
        expect(
          isExpectedFailure('Request failed\nHTTP status code = 500'),
          true,
        );
      },
    );

    test('the Rust http stack failing is the same network failure', () {
      // #933, a transport error one layer below SocketException.
      expect(
        isExpectedFailure(
          '[RhttpUnknownException] hyper_util::client::legacy::Error',
        ),
        true,
      );
    });

    test('and what a failed download decodes to afterwards', () {
      // #927, whose own recent-errors block shows two failed page loads
      // seconds before it. The bytes that arrived were not an image.
      expect(isExpectedFailure('Exception: Could not decompress image.'), true);
      expect(isExpectedFailure('Exception: Invalid image data'), true);
    });

    test('an app bug is not one of them', () {
      expect(
        isExpectedFailure(
          "Runtime Error: Undefined property or method 'toList'",
        ),
        false,
      );
      expect(
        isExpectedFailure('Null check operator used on a null value'),
        false,
      );
      expect(
        isExpectedFailure('PanicException(Expect rustls-platform-verifier)'),
        false,
      );
    });

    test('is kept, but does not interrupt the reader', () async {
      final directory = Directory.systemTemp.createTempSync('expected');
      addTearDown(() => directory.deleteSync(recursive: true));
      await CrashReports.init(directory);

      CrashReports.record(
        source: 'FlutterError',
        error: 'Bad state: Failed to load https://example.test/...',
      );

      expect(CrashReports.reports, hasLength(1), reason: 'still recorded');
      expect(CrashReports.hasUnseen, false, reason: 'but no banner');
    });

    test('a real bug alongside one still interrupts', () async {
      final directory = Directory.systemTemp.createTempSync('mixed');
      addTearDown(() => directory.deleteSync(recursive: true));
      await CrashReports.init(directory);

      CrashReports.record(
        source: 'FlutterError',
        error: 'Bad state: Failed to load https://example.test/...',
      );
      CrashReports.record(source: 'FlutterError', error: 'Null check operator');

      expect(CrashReports.hasUnseen, true);
    });

    test(
      'an extension failure is kept without becoming an unseen app bug',
      () async {
        final directory = Directory.systemTemp.createTempSync('extension');
        addTearDown(() => directory.deleteSync(recursive: true));
        await CrashReports.init(directory);

        CrashReports.record(
          source: 'updateMangaDetail',
          error: 'FormatException: malformed source payload',
        );

        expect(CrashReports.reports, hasLength(1));
        expect(CrashReports.hasUnseen, false);
      },
    );
  });

  group('an extension failure', () {
    test('is told apart from an app bug', () {
      // #914, filed here because the screen offered a button pointing at this
      // repository.
      expect(
        isExtensionFailure(
          "Runtime Error: Undefined property or method 'toList' on bi<qOb, dynamic>.",
        ),
        true,
      );
      expect(
        isExtensionFailure(
          "Native error during bridged method call 'forEach' on List",
        ),
        true,
      );
    });

    test('a Mihon extension failing is one too', () {
      // #935: the source answered 500 and the extension's deserialisation
      // reported a missing field, named by its JVM package.
      expect(
        isExtensionFailure(
          "Field 'largeImage' is required for type with serial name "
          "'eu.kanade.tachiyomi.extension.en.atsumaru.MangaDto', but it was "
          "missing at path: \$.mangaPage",
        ),
        true,
      );
    });

    test('and an LNReader plugin returning nothing usable', () {
      // #936, in both the old wording and the clearer one that replaced it.
      expect(isExtensionFailure('path is null'), true);
      expect(
        isExtensionFailure(
          'Exception: The source returned a novel with no path, so it cannot '
          'be opened. This is the extension rather than Mangayomi.',
        ),
        true,
      );
    });

    test('uses the recorder source when the exception text is generic', () {
      // #961: the message itself is a normal FormatException. The source tag
      // is what proves the malformed value came back from an extension.
      expect(
        isExtensionFailure(
          'FormatException: Scheme not starting with alphabetic character',
          source: 'updateMangaDetail',
        ),
        true,
      );
    });

    test('recognises interpreter frames caught by a global handler', () {
      expect(
        isExtensionFailure(
          'Bad state: no element',
          source: 'FlutterError',
          stack: '#0 package:mangayomi/eval/javascript/service.dart:10',
        ),
        true,
      );
    });

    test('an app bug is not one', () {
      expect(
        isExtensionFailure('Null check operator used on a null value'),
        false,
      );
      expect(
        isExtensionFailure('PanicException(Expect rustls-platform-verifier)'),
        false,
      );
      expect(
        isExtensionFailure('Bad state: Failed to load https://a.test/...'),
        false,
      );
    });
  });

  group('a reportable failure', () {
    test('must be an app failure rather than network or extension noise', () {
      expect(
        isReportableFailure(
          CrashReport(
            time: DateTime.utc(2026),
            source: 'FlutterError',
            error: 'Null check operator used on a null value',
          ),
        ),
        true,
      );
      expect(
        isReportableFailure(
          CrashReport(
            time: DateTime.utc(2026),
            source: 'FlutterError',
            error: 'Bad state: Failed to load https://cdn.jsdelivr.net/...',
          ),
        ),
        false,
      );
      expect(
        isReportableFailure(
          CrashReport(
            time: DateTime.utc(2026),
            source: 'updateMangaDetail',
            error: 'FormatException: malformed source payload',
          ),
        ),
        false,
      );
    });

    test('extension context wins over a generic HTTP classification', () {
      final report = CrashReport(
        time: DateTime.utc(2026),
        source: 'updateMangaDetail',
        error: 'Source response failed\nstatusCode: 500',
      );

      expect(crashReportScope(report), CrashReportScope.extension);
    });
  });

  group('recent tracker regressions', () {
    final cases =
        <({int issue, String source, String error, CrashReportScope scope})>[
          (
            issue: 966,
            source: 'FlutterError',
            error:
                'IsarError: An async write transaction is already in progress',
            scope: CrashReportScope.app,
          ),
          (
            issue: 964,
            source: 'runZonedGuarded',
            error: 'Null check operator used on a null value',
            scope: CrashReportScope.app,
          ),
          (
            issue: 963,
            source: 'updateMangaDetail',
            error:
                'No such host is known (mangapill.comhttps)\nstatusCode: 500',
            scope: CrashReportScope.extension,
          ),
          (
            issue: 962,
            source: 'updateMangaDetail',
            error: "Runtime Error: Undefined property or method 'toList'",
            scope: CrashReportScope.extension,
          ),
          (
            issue: 961,
            source: 'updateMangaDetail',
            error: 'FormatException: Scheme not starting with alphabetic character',
            scope: CrashReportScope.extension,
          ),
          (
            issue: 960,
            source: 'FlutterError',
            error: 'Bad state: Failed to load https://raw.githubusercontent.com/...',
            scope: CrashReportScope.external,
          ),
          (
            issue: 953,
            source: 'FlutterError',
            error: 'Bad state: Failed to load data:image/gif;base64,x',
            scope: CrashReportScope.external,
          ),
          (
            issue: 935,
            source: 'updateMangaDetail',
            error: "Field 'largeImage' is required for type with serial name",
            scope: CrashReportScope.extension,
          ),
          (
            issue: 933,
            source: 'FlutterError',
            error: '[RhttpUnknownException] hyper_util::client::legacy::Error',
            scope: CrashReportScope.external,
          ),
          (
            issue: 927,
            source: 'FlutterError',
            error: 'Exception: Could not decompress image.',
            scope: CrashReportScope.external,
          ),
        ];

    for (final sample in cases) {
      test('#${sample.issue} is ${sample.scope.name}', () {
        final report = CrashReport(
          time: DateTime.utc(2026),
          source: sample.source,
          error: sample.error,
        );

        expect(crashReportScope(report), sample.scope);
        expect(
          isReportableFailure(report),
          sample.scope == CrashReportScope.app,
        );
      });
    }
  });

  group('reporting the same fault twice', () {
    late Directory directory;

    setUp(() async {
      CrashReports.resetForTest();
      directory = Directory.systemTemp.createTempSync('reported');
      await CrashReports.init(directory);
    });

    tearDown(() {
      CrashReports.resetForTest();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    test('is refused once it has been sent', () {
      CrashReports.record(source: 'test', error: 'PanicException(boom)');
      final report = CrashReports.latest!;

      expect(CrashReports.wasReported(report), false);
      CrashReports.markReported(report);
      expect(CrashReports.wasReported(report), true);
    });

    test('matches the same fault across runs, ids and all', () {
      // #917 and #918 are one crash filed twice. The numbers in a message
      // change between runs; the fault does not.
      expect(
        fingerprintOf('Failed at offset 4821 in isolate 3'),
        fingerprintOf('Failed at offset 9902 in isolate 7'),
      );
      expect(
        fingerprintOf('Null check operator used on a null value'),
        isNot(fingerprintOf('Bad state: no element')),
      );
    });

    test('survives a restart, or the reader is asked again', () async {
      CrashReports.record(source: 'test', error: 'PanicException(boom)');
      CrashReports.markReported(CrashReports.latest!);

      CrashReports.resetForTest();
      await CrashReports.init(directory);

      expect(CrashReports.wasReported(CrashReports.latest!), true);
    });

    test('a file written by an older build is still read', () async {
      // That build stored a bare list rather than an object.
      File(p.join(directory.path, 'crash_reports.json')).writeAsStringSync(
        '[{"time":"2026-08-25T10:00:00.000","source":"test","error":"old"}]',
      );
      CrashReports.resetForTest();

      await CrashReports.init(directory);

      expect(CrashReports.reports, hasLength(1));
      expect(CrashReports.latest!.error, 'old');
    });
  });

  group('the issue link', () {
    final report = CrashReport(
      time: DateTime.utc(2026, 8, 22, 21, 35),
      source: 'PlatformDispatcher',
      error: 'RangeError: index 4 is outside a list of length 2',
      stack: '#0 somewhere\n#1 elsewhere',
      screen: '/browse',
    );

    test('opens the repository form with the fields already filled', () {
      final url = buildIssueUrl(report, appVersion: '0.8.8', device: 'Pixel 5');

      expect(url.host, 'github.com');
      expect(url.path, '/kodjodevf/mangayomi/issues/new');
      expect(url.queryParameters['template'], 'report_issue.yml');
      expect(url.queryParameters['mangayomi-version'], '0.8.8');
      expect(url.queryParameters['device'], 'Pixel 5');
      expect(url.queryParameters['title'], contains('RangeError'));
      expect(url.queryParameters['title'], contains('/browse'));
    });

    test('says what happened and what the app thinks caused it', () {
      final url = buildIssueUrl(report, appVersion: '0.8.8', device: 'Pixel 5');

      expect(url.queryParameters['reproduce-steps'], contains('/browse'));
      expect(url.queryParameters['actual-behavior'], contains('RangeError'));
      expect(url.queryParameters['actual-behavior'], contains('Likely cause'));
      expect(url.queryParameters['other-details'], contains('#0 somewhere'));
    });

    test('is a link, so nothing is sent by building it', () {
      final url = buildIssueUrl(report, appVersion: '0.8.8', device: 'Pixel 5');
      expect(url.scheme, 'https');
      // Everything travels as query parameters on a page the reader lands on
      // and can read before submitting.
      expect(url.queryParameters.keys, contains('actual-behavior'));
    });

    test('refuses to build links for external and extension failures', () {
      final external = CrashReport(
        time: DateTime.utc(2026),
        source: 'FlutterError',
        error: 'Bad state: Failed to load https://cdn.example/...',
      );
      final extension = CrashReport(
        time: DateTime.utc(2026),
        source: 'updateMangaDetail',
        error: 'FormatException: malformed source payload',
      );

      expect(
        () => buildIssueUrl(external, appVersion: '1', device: 'x'),
        throwsArgumentError,
      );
      expect(
        () => buildIssueUrl(extension, appVersion: '1', device: 'x'),
        throwsArgumentError,
      );
    });

    test(
      'a long stack is truncated rather than silently dropped by GitHub',
      () {
        final huge = CrashReport(
          time: DateTime.utc(2026),
          source: 'test',
          error: 'boom',
          stack: List.filled(500, '#0 a very long frame indeed').join('\n'),
        );

        final url = buildIssueUrl(huge, appVersion: '1', device: 'x');

        expect(url.queryParameters['other-details']!.length, lessThan(2600));
        expect(url.queryParameters['other-details'], contains('truncated'));
      },
    );

    test('the complete encoded link stays within GitHub-safe bounds', () {
      final huge = CrashReport(
        time: DateTime.utc(2026),
        source: 'test',
        error: List.filled(500, 'failure with punctuation: []').join(' '),
        stack: List.filled(500, '#0 a very long frame indeed').join('\n'),
      );
      final logs = List.filled(
        500,
        '[time][source] another long diagnostic line',
      ).join('\n');

      final url = buildIssueUrl(
        huge,
        appVersion: '1',
        device: 'desktop',
        logs: logs,
      );

      expect(url.toString().length, lessThanOrEqualTo(6000));
      expect(url.queryParameters['actual-behavior'], contains('failure'));
    });
  });
}
