import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/crash_report.dart';

void main() {
  group('the extension server address', () {
    test('is completed as the hint suggests typing it', () {
      expect(normalizeProxyServer('10.0.0.5'), 'http://10.0.0.5:8080');
      expect(normalizeProxyServer('10.0.0.5:9000'), 'http://10.0.0.5:9000');
      expect(normalizeProxyServer('localhost'), 'http://localhost:8080');
      expect(
        normalizeProxyServer('https://example.com'),
        'https://example.com',
      );
      expect(
        normalizeProxyServer('http://127.0.0.1:8080'),
        'http://127.0.0.1:8080',
      );
      // A host that merely starts with "http" still needs its scheme.
      expect(normalizeProxyServer('httpbox.lan'), 'http://httpbox.lan');
    });

    test('stays empty when cleared, rather than a bare "http://"', () {
      expect(normalizeProxyServer(''), '');
      expect(normalizeProxyServer('  '), '');
    });

    group('as set', () {
      late Directory directory;

      setUpAll(() async {
        TestWidgetsFlutterBinding.ensureInitialized();
        // The binding answers every request with a 400; step out of it for
        // the one download Isar needs.
        final overrides = HttpOverrides.current;
        HttpOverrides.global = null;
        try {
          await Isar.initializeIsarCore(download: true);
        } finally {
          HttpOverrides.global = overrides;
        }
      });

      setUp(() async {
        directory = Directory.systemTemp.createTempSync('browse_state');
        isar = await Isar.open(
          [SettingsSchema, SourceSchema],
          directory: directory.path,
          name: 'browse_${directory.path.hashCode}',
        );
        isar.writeTxnSync(() => isar.settings.putSync(Settings()));
      });

      tearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });

      // The provider lives the whole session, and every Mihon call parses
      // what it holds: a bare IP failed them all until the next launch.
      test('is completed at once, and stored completed', () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        container
            .read(androidProxyServerStateProvider.notifier)
            .set('10.0.0.5');

        expect(
          container.read(androidProxyServerStateProvider),
          'http://10.0.0.5:8080',
        );
        // set() queues its write; this waits for it.
        await settingsRepository.transaction(() {});
        expect(
          settingsRepository.current.androidProxyServer,
          'http://10.0.0.5:8080',
        );
      });
    });
  });

  group('a repository response', () {
    Iterable<CrashReport> recorded() =>
        CrashReports.reports.where((r) => r.source == 'browse_state_provider');

    test('that is a source list is a repository', () {
      expect(checkValidUrl(http.Response('[{"name": "Source"}]', 200)), isTrue);
    });

    // A typo's 404 page, or a repository's GitHub page: the reader's input,
    // not a Mangayomi bug to be offered for filing.
    test('that is not JSON is not a repository, nor an error report', () {
      final before = recorded().length;

      expect(checkValidUrl(http.Response('<html></html>', 404)), isFalse);
      expect(checkValidUrl(http.Response('<html></html>', 200)), isFalse);

      expect(recorded().length, before);
    });
  });
}
