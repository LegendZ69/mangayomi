import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart';
import 'package:mangayomi/services/get_html_content.dart';

/// The text the reader would show for [wire], tags dropped.
String _text(String wire) => parse(chapterHtmlFromWire(wire)).body!.text;

void main() {
  group('a chapter handed over as a JSON string literal', () {
    test('keeps the line break a site wrapped a paragraph at', () {
      final wire = jsonEncode('<p>He paused at the\ndoor and listened.</p>');

      expect(_text(wire), 'He paused at the\ndoor and listened.');
    });

    test('keeps the lines of preformatted text apart', () {
      final wire = jsonEncode('<pre>first line\r\n\tsecond line</pre>');

      final html = chapterHtmlFromWire(wire);

      expect(html, contains('first line'));
      expect(html, isNot(contains(r'\r')));
      // The HTML parser reads CRLF as one line break.
      expect(_text(wire), 'first line\n\tsecond line');
    });

    test('keeps a backslash that only looks like an escape', () {
      final wire = jsonEncode(r'<p>Saved to C:\novels\taken</p>');

      expect(_text(wire), r'Saved to C:\novels\taken');
    });

    test('decodes quotes and unicode escapes', () {
      expect(
        _text(r'"<p class=\"line\">\u201cHello,\u201d she said.</p>"'),
        '“Hello,” she said.',
      );
      expect(
        chapterHtmlFromWire(jsonEncode('<p class="line">x</p>')),
        contains('<p class="line">x</p>'),
      );
    });

    test('keeps angle brackets and ampersands in the text as text', () {
      final wire = jsonEncode(
        '<p>&lt;Skill: Fireball Lv.2&gt; at HP&lt;50% &amp; '
        'a literal &amp;lt;</p><p>&lt;script&gt;x()&lt;/script&gt;</p>',
      );

      final html = parse(chapterHtmlFromWire(wire));

      expect(
        html.body!.text,
        '<Skill: Fireball Lv.2> at HP<50% & a literal &lt;'
        '<script>x()</script>',
      );
      expect(html.querySelectorAll('script'), isEmpty);
    });

    test('is wrapped for the reader, scripts removed', () {
      final html = chapterHtmlFromWire(
        jsonEncode('<p>Text</p><script>track()</script>'),
      );

      expect(html, '<div id="readerViewContent"><p>Text</p></div>');
    });
  });

  group('anything else keeps its old handling', () {
    test('plain HTML from a Dart extension', () {
      expect(
        chapterHtmlFromWire('<p>Plain\nchapter</p>'),
        '<div id="readerViewContent"><p>Plain\nchapter</p></div>',
      );
    });

    test('quoted text that is not valid JSON', () {
      // A lone backslash before a space is no JSON escape.
      expect(
        chapterHtmlFromWire(r'''"<p>It\'s a \ test</p>"'''),
        '<div id="readerViewContent"><p>It\'s a \\ test</p></div>',
      );
    });
  });
}
