import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/aidoku/aidoku_ext_dart.dart' as aidoku;
import 'package:mangayomi/eval/aidoku/service.dart';
import 'package:mangayomi/models/source.dart';

/// Mangayomi makes one source row per language of an Aidoku package, all
/// with the same package id. Their settings were kept under that id with a
/// bare-key mirror, and a default was only written when neither was set:
/// the row loaded first chose the language of every other one, and opening
/// the French row's settings saved English as its own.
///
/// No engine is loaded here; the store keeps its values all the same.
void main() {
  test('each namespace gets its own default language', () {
    aidoku.Source.initSettings(
      null,
      ['en', 'fr'],
      [],
      [],
      'multi.test',
      defaultLanguage: 'en',
      settingsNamespace: 'test-en',
    );
    aidoku.Source.initSettings(
      null,
      ['en', 'fr'],
      [],
      [],
      'multi.test',
      defaultLanguage: 'fr',
      settingsNamespace: 'test-fr',
    );

    expect(aidoku.SettingsStore.shared.object('test-en.languages'), ['en']);
    expect(aidoku.SettingsStore.shared.object('test-fr.languages'), ['fr']);
    // Nothing under the bare key, which every source would read.
    expect(aidoku.SettingsStore.shared.object('languages'), isNull);
  });

  test('the second language row of a package shows its own language', () {
    final aix = base64Encode(
      ZipEncoder().encodeBytes(
        Archive()..addFile(
          ArchiveFile.string(
            'Payload/source.json',
            jsonEncode({
              'info': {
                'id': 'multi.namespaced',
                'name': 'Namespaced',
                'languages': ['en', 'fr'],
              },
            }),
          ),
        ),
      ),
    );
    Source row(int id, String lang) =>
        Source(id: id, name: 'Namespaced', lang: lang, sourceCode: aix)
          ..sourceCodeLanguage = SourceCodeLanguage.aidoku;

    List<String>? languages(Source source) =>
        AidokuExtensionService(source)
            .getSourcePreferences()
            .firstWhere((p) => p.key == 'languages')
            .multiSelectListPreference
            ?.values;

    expect(languages(row(9001, 'en')), ['en']);
    expect(languages(row(9002, 'fr')), ['fr']);
  });
}
