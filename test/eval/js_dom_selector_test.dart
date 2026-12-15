import 'dart:convert';

import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:mangayomi/eval/javascript/dom_selector.dart';

void main() {
  const page =
      '<div id="info"><a href="/c1">One</a><a href="/c2">Two</a></div>';

  late JavascriptRuntime runtime;
  late int parses;

  setUp(() {
    runtime = getJavascriptRuntime();
    parses = 0;
    JsDomSelector(
      runtime,
      parseHtml: (html) {
        parses++;
        return html_parser.parse(html);
      },
    ).init();
    runtime.evaluate('const doc = new Document(${jsonEncode(page)});');
  });

  String eval(String code) {
    final result = runtime.evaluate(code);
    expect(result.isError, isFalse, reason: result.stringResult);
    return result.stringResult;
  }

  /// The Element methods sent channel names the Dart side never registered
  /// ("xpath", "xpathFirst"), and hasAttr sent the page's html where the
  /// handler reads the element key.
  group('an Element from select reaches its handlers', () {
    test('xpath', () {
      eval('''const div = doc.selectFirst("div");''');
      expect(eval('div.xpath("//a/@href").length'), '2');
    });

    test('xpathFirst', () {
      eval('''const div = doc.selectFirst("div");''');
      expect(eval('div.xpathFirst("//a/@href")'), '/c1');
    });

    test('hasAttr', () {
      eval('''const div = doc.selectFirst("div");''');
      expect(eval('div.hasAttr("id")'), 'true');
      expect(eval('div.hasAttr("data-src")'), 'false');
    });
  });

  test('reading one page several times parses it once', () {
    eval('''
      doc.selectFirst("div");
      doc.selectFirst("a");
      doc.select("a");
      doc.xpath("//a/@href");
    ''');
    expect(parses, 1);

    eval('new Document("<p>other</p>").selectFirst("p");');
    expect(parses, 2);
  });
}
