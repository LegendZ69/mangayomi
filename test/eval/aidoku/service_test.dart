import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/aidoku/aidoku_ext_dart.dart' as aidoku;
import 'package:mangayomi/eval/aidoku/service.dart';
import 'package:mangayomi/eval/model/filter.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/extension_preferences_service.dart';
import 'package:mangayomi/src/rust/api/aidoku_wasm.dart' as rust;

import 'fixture_service.dart';

/// A client whose response sends its headers and then nothing more.
class _StallingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(StreamController<List<int>>().stream, 200);
}

void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    aidoku.SettingsStore.shared.clear();
    directory = Directory.systemTemp.createTempSync('aidoku_service');
    isar = await Isar.open(
      [SourceSchema, SourcePreferenceSchema, SourcePreferenceStringValueSchema],
      directory: directory.path,
      name: 'aidoku_service_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    aidoku.SettingsStore.shared.clear();
    await dbWriteQueue.run(() async {});
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// Where [source]'s values are kept in the settings store.
  String ns(Source source) =>
      AidokuExtensionService.settingsNamespaceFor(source);

  Future<void> saveRow(SourcePreference pref) =>
      isar.writeTxn(() => isar.sourcePreferences.put(pref));

  test('an engine that will not load says why, in a few words', () async {
    final service = FixtureAidokuService(
      fixtureSource(fixtureAix()),
      runnerError: StateError('boom'),
    );
    addTearDown(service.dispose);

    // Before, the error was dropped and the package retried as a path: a
    // FileSystemException carrying the whole base64 text.
    final error = await service.fetchFilterList().then<Object?>(
      (_) => null,
      onError: (Object e) => e,
    );
    expect(error.toString(), contains('boom'));
    expect(error.toString().length, lessThan(500));
  });

  group('segment settings', () {
    final settings = [
      {
        'type': 'segment',
        'key': 'quality',
        'title': 'Quality',
        'options': ['Low', 'High'],
        'default': 1,
      },
    ];

    test('are saved and sent as the int the source reads', () async {
      final source = fixtureSource(fixtureAix(settings: settings));
      await isar.writeTxn(() => isar.sources.put(source));
      final service = FixtureAidokuService(source);
      addTearDown(service.dispose);

      final pref = service.getSourcePreferences().single;
      pref.listPreference!.valueIndex = 0;
      setPreferenceSetting(pref, source);

      expect(aidoku.SettingsStore.shared.object('${ns(source)}.quality'), 0);
    });

    test('saved before as strings, go back as ints', () async {
      final source = fixtureSource(fixtureAix(settings: settings));
      await saveRow(
        SourcePreference(
          sourceId: source.id,
          key: 'quality',
          listPreference: ListPreference(
            title: 'Quality',
            entries: ['Low', 'High'],
            entryValues: ['0', '1'],
            valueIndex: 0,
          ),
        ),
      );
      final service = FixtureAidokuService(source);
      addTearDown(service.dispose);

      await service.getDetail('|abc');

      expect(aidoku.SettingsStore.shared.object('${ns(source)}.quality'), 0);
    });
  });

  test('a multi-select without a default starts with nothing chosen', () {
    final service = FixtureAidokuService(
      fixtureSource(
        fixtureAix(
          settings: [
            {
              'type': 'multi-select',
              'key': 'excludedGenres',
              'title': 'Excluded genres',
              'values': ['a', 'b', 'c'],
            },
          ],
        ),
      ),
    );
    addTearDown(service.dispose);

    final pref = service.getSourcePreferences().single;
    expect(pref.multiSelectListPreference!.values, isEmpty);
  });

  test('an optional text left empty is not sent as ""', () async {
    final source = fixtureSource(
      fixtureAix(
        settings: [
          {'type': 'text', 'key': 'domain', 'title': 'Custom domain'},
        ],
      ),
    );
    await saveRow(
      SourcePreference(
        sourceId: source.id,
        key: 'domain',
        editTextPreference: EditTextPreference(
          title: 'Custom domain',
          value: '',
        ),
      ),
    );
    // As left by an earlier value in this session.
    aidoku.SettingsStore.shared.setValue('${ns(source)}.domain', 'x');
    final service = FixtureAidokuService(source);
    addTearDown(service.dispose);

    await service.getDetail('|abc');

    expect(aidoku.SettingsStore.shared.object('${ns(source)}.domain'), isNull);
    expect(aidoku.SettingsStore.shared.object('domain'), isNull);
  });

  group('image headers', () {
    test("never take another source's address", () {
      aidoku.SettingsStore.shared.setValue('url', 'https://other.example');
      final service = FixtureAidokuService(fixtureSource(fixtureAix()));
      addTearDown(service.dispose);

      final headers = service.getHeaders();
      expect(headers['Referer'], 'https://fixture.example/');
      expect(headers['Origin'], 'https://fixture.example');
    });

    test("follow the source's mirror over the copy saved at install", () async {
      final source = fixtureSource(
        fixtureAix(),
        headers: jsonEncode({
          'Referer': 'https://other.example/',
          'Origin': 'https://other.example',
          'X-Kept': 'yes',
        }),
      );
      await saveRow(
        SourcePreference(
          sourceId: source.id,
          key: 'url',
          listPreference: ListPreference(
            title: 'BASE_URL',
            entries: ['https://fixture.example', 'https://mirror.example'],
            entryValues: ['https://fixture.example', 'https://mirror.example'],
            valueIndex: 1,
          ),
        ),
      );
      final service = FixtureAidokuService(source);
      addTearDown(service.dispose);

      final headers = service.getHeaders();
      expect(headers['Referer'], 'https://mirror.example/');
      expect(headers['Origin'], 'https://mirror.example');
      expect(headers['X-Kept'], 'yes');
    });
  });

  test('filters are asked for only where they are used', () async {
    final runner = FakeRunner(
      features: const aidoku.SourceFeatures(dynamicFilters: true),
    );
    final service = FixtureAidokuService(
      fixtureSource(fixtureAix()),
      runner: runner,
    );
    addTearDown(service.dispose);

    await service.getDetail('|abc');
    await service.getPageList('|ch|abc|');
    expect(runner.filterCalls, 0);

    await service.fetchFilterList();
    expect(runner.filterCalls, 1);
  });

  test("a check filter shows its name, not its group's title", () {
    final service = FixtureAidokuService(
      fixtureSource(
        fixtureAix(
          filters: [
            {
              'type': 'check',
              'id': 'hasAvailableChapters',
              'title': 'Other options',
              'name': 'Has available chapters',
              'default': true,
            },
          ],
        ),
      ),
    );
    addTearDown(service.dispose);

    final filter = service.getFilterList().filters.single as CheckBoxFilter;
    expect(filter.name, 'Has available chapters');
    expect(filter.type, 'hasAvailableChapters');
  });

  test('an entry without an address is sent none and keeps its link', () async {
    final runner = FakeRunner();
    final service = FixtureAidokuService(
      fixtureSource(fixtureAix()),
      runner: runner,
    );
    addTearDown(service.dispose);

    final first = await service.getDetail('|abc');
    final second = await service.getDetail(first.link!);

    expect(runner.askedManga.map((m) => m.url), [null, null]);
    expect(first.link, '|abc');
    expect(second.link, '|abc');
  });

  test('a body that never ends times out like a silent server', () async {
    final service = FixtureAidokuService(
      fixtureSource(fixtureAix()),
      client: _StallingClient(),
    );
    addTearDown(service.dispose);

    final response = await service
        .handleRequest(
          rust.AidokuNetRequest(
            method: 'GET',
            url: 'https://fixture.example/slow',
            headers: const [],
            timeoutMs: BigInt.from(50),
          ),
        )
        .timeout(const Duration(seconds: 5));

    expect(response.error, isNotNull);
    expect(response.statusCode, 0);
  });
}
