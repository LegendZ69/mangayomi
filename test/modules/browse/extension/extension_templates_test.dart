import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/extension/widgets/extension_templates.dart';

/// The header of a new JavaScript extension is built from what was typed into
/// the form, and a quote in it used to end the string early.
void main() {
  Map<String, dynamic> header(Source source) {
    final code = jsExtensionTemplate(source);
    const start = 'const mangayomiSources = ';
    final from = code.indexOf(start) + start.length;
    final to = code.indexOf('];', from) + 1;
    // JSON is a subset of JavaScript, so a header that decodes also parses.
    return (jsonDecode(code.substring(from, to)) as List).single;
  }

  test('quotes and backslashes in the fields survive', () {
    final decoded = header(
      Source(
        name: 'A "b"',
        lang: 'en',
        baseUrl: 'https://example.org',
        notes: r'Needs the "domain" setting, c:\d',
        version: '0.0.1',
      ),
    );
    expect(decoded['name'], 'A "b"');
    expect(decoded['notes'], r'Needs the "domain" setting, c:\d');
    expect(decoded['baseUrl'], 'https://example.org');
  });

  test('plain fields come out as before', () {
    final code = jsExtensionTemplate(
      Source(name: 'Demo', lang: 'en', version: '0.0.1'),
    );
    expect(code, contains('"name": "Demo",'));
    expect(code, contains('"lang": "en",'));
    expect(code, contains('"version": "0.0.1",'));
  });
}
