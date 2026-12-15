import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/source_preference_repository.dart';
import 'package:mangayomi/services/extension_preferences_service.dart';

/// #1165: an extension's settings page offered what the extension declared
/// the first time a setting was read, not what it declares now. A
/// multi-select first stored with no options never had any, and a list
/// whose options were replaced kept offering the old ones.
void main() {
  late Directory directory;

  const code = '''
class DefaultExtension extends MProvider {
    getSourcePreferences() {
        return [{
            key: "genres",
            multiSelectListPreference: {
                title: "Excluded genres",
                summary: "",
                entries: ["Action", "Drama", "Horror"],
                entryValues: ["action", "drama", "horror"],
                values: [],
            },
        }, {
            key: "mirror",
            listPreference: {
                title: "Mirror",
                summary: "",
                valueIndex: 0,
                entries: ["New", "Second", "Third"],
                entryValues: ["https://new.test", "https://second.test", "https://third.test"],
            },
        }];
    }
}
''';

  Source source() => Source(
    id: 1165,
    name: 'Settings that change',
    lang: 'en',
    baseUrl: 'https://example.test',
    sourceCode: code,
  )..sourceCodeLanguage = SourceCodeLanguage.javascript;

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
    directory = Directory.systemTemp.createTempSync('current_source_prefs');
    isar = await Isar.open(
      [SourceSchema, SourcePreferenceSchema, SourcePreferenceStringValueSchema],
      directory: directory.path,
      name: 'current_source_prefs_${directory.path.hashCode}',
    );
    await isar.writeTxn(() async {
      await isar.sources.put(source());
      // As stored from an earlier version of the extension.
      await isar.sourcePreferences.putAll([
        SourcePreference(
          sourceId: 1165,
          key: 'genres',
          multiSelectListPreference: MultiSelectListPreference(
            title: 'Excluded genres',
            entries: [],
            entryValues: [],
            values: ['horror'],
          ),
        ),
        SourcePreference(
          sourceId: 1165,
          key: 'mirror',
          listPreference: ListPreference(
            title: 'Mirror',
            valueIndex: 1,
            entries: ['Dead', 'Third'],
            entryValues: ['https://dead.test', 'https://third.test'],
          ),
        ),
      ]);
    });
  });

  tearDown(() async {
    await dbWriteQueue.run(() async {});
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('the options are the ones declared now, the choices kept', () async {
    final prefs = currentSourcePreferences(source());

    final genres = prefs.firstWhere((p) => p.key == 'genres');
    expect(genres.multiSelectListPreference!.entryValues, [
      'action',
      'drama',
      'horror',
    ]);
    expect(genres.multiSelectListPreference!.values, ['horror']);
    final mirror = prefs.firstWhere((p) => p.key == 'mirror').listPreference!;
    expect(mirror.entries, ['New', 'Second', 'Third']);
    expect(mirror.entryValues![mirror.valueIndex!], 'https://third.test');

    // And stored so, which the extension reads its settings from.
    await dbWriteQueue.run(() async {});
    expect(
      getPreferenceValue(1165, 'mirror', source: source()),
      'https://third.test',
    );
    expect(
      sourcePreferenceRepository
          .findByKey(1165, 'genres')!
          .multiSelectListPreference!
          .entries,
      ['Action', 'Drama', 'Horror'],
    );
    expect(sourcePreferenceRepository.getAllForSource(1165), hasLength(2));
  });

  test('a choice no longer offered goes back to the default', () {
    final merged = withStoredValue(
      SourcePreference(
        key: 'mirror',
        listPreference: ListPreference(
          valueIndex: 0,
          entries: ['New'],
          entryValues: ['https://new.test'],
        ),
      ),
      SourcePreference(
        key: 'mirror',
        listPreference: ListPreference(
          valueIndex: 0,
          entries: ['Dead'],
          entryValues: ['https://dead.test'],
        ),
      ),
    );
    expect(merged.listPreference!.valueIndex, 0);
    expect(merged.listPreference!.entryValues, ['https://new.test']);
  });
}
