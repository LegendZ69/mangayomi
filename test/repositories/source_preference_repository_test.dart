import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/source_preference_repository.dart';

/// A Mihon extension's settings are shown from the JSON on its row, whose
/// entries carry no id: each change must still land on the one row that holds
/// the key, not insert another one.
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
    directory = Directory.systemTemp.createTempSync('source_preference');
    isar = await Isar.open(
      [SourceSchema, SourcePreferenceSchema],
      directory: directory.path,
      name: 'source_preference_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('changing a Mihon setting updates its one row', () async {
    final source = Source(id: 7, isAdded: true)
      ..sourceCodeLanguage = SourceCodeLanguage.mihon
      ..preferenceList = jsonEncode([
        {
          'key': 'hd',
          'switchPreferenceCompat': {'title': 'HD', 'value': false},
        },
      ]);
    await isar.writeTxn(() => isar.sources.put(source));

    // As the extension page does: decode the list, change, save.
    Future<void> change(bool value) {
      final shown = (jsonDecode(source.preferenceList!) as List)
          .map((e) => SourcePreference.fromJson(e))
          .single;
      shown.switchPreferenceCompat!.value = value;
      return sourcePreferenceRepository.save(
        shown,
        source,
        sourcePreferenceRepository.findByKey(source.id, 'hd'),
      );
    }

    await change(true);
    await change(false);
    await change(true);

    final rows = sourcePreferenceRepository.getAll();
    expect(rows, hasLength(1));
    expect(rows.single.sourceId, 7);
    expect(
      sourcePreferenceRepository
          .findByKey(7, 'hd')!
          .switchPreferenceCompat!
          .value,
      isTrue,
    );
    final stored = jsonDecode(isar.sources.getSync(7)!.preferenceList!) as List;
    expect(stored.single['id'], isNull);
    expect(stored.single['switchPreferenceCompat']['value'], isTrue);
  });
}
