import 'dart:convert';

import 'package:flutter_qjs/flutter_qjs.dart' show JavascriptRuntime;
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/lnreader/js_htmlparser.dart';
import 'package:mangayomi/eval/lnreader/service.dart';

/// The htmlparser2 Parser that LNReader plugins (the LightNovelWP and
/// ReadNovelFull templates among them) walk listings and chapter lists with.
void main() {
  late JavascriptRuntime runtime;

  setUp(() {
    runtime = getJavascriptRuntime();
    JsHtmlParser(runtime).init();
  });

  /// Parses [html] and returns what the handlers saw, as a list of
  /// "open name {attrs}", "close name" and "text ..." lines.
  List<String> events(String html, {String parserOptions = '{}'}) {
    final result = runtime.evaluate('''
      (() => {
        const seen = [];
        const parser = new Parser({
          onopentag(name, attrs) { seen.push("open " + name + " " + JSON.stringify(attrs)); },
          onclosetag(name) { seen.push("close " + name); },
          ontext(text) { if (text.trim()) seen.push("text " + text.trim()); }
        }, $parserOptions);
        parser.write(${jsonEncode(html)});
        parser.end();
        return JSON.stringify(seen);
      })()
    ''');
    expect(result.isError, isFalse, reason: result.stringResult);
    return (jsonDecode(result.stringResult) as List).cast<String>();
  }

  List<String> opened(List<String> events) => [
    for (final e in events)
      if (e.startsWith('open ')) e.split(' ')[1],
  ];

  test('an apostrophe in text does not hide the tags after it', () {
    final seen = events(
      '<li><a href="/n1">Don\'t Stop</a></li>'
      '<li><a href="/n2">Second Novel</a></li>'
      '<li><a href="/n3">It\'s Third</a></li>'
      '<li><a href="/n4">Fourth "Quoted</a></li>'
      '<li><a href="/n5">Fifth</a></li>',
    );

    expect(
      [
        for (final e in seen)
          if (e.startsWith('open a')) jsonDecode(e.split(' ')[2])['href'],
      ],
      ['/n1', '/n2', '/n3', '/n4', '/n5'],
    );
    expect(seen, contains("text It's Third"));
  });

  test('a "<" in a script opens no tag', () {
    final seen = events(
      '<script>var s = "<b>" + \'<i>\';</script><p class="x">After</p>',
    );

    expect(opened(seen), ['script', 'p']);
    expect(seen, contains('text After'));
  });

  test('a self-closing tag ends where it closes', () {
    final seen = events(
      '<a href="/n"><img src="c.jpg" /><span class="title">Name</span></a>'
      '<p>one<br/>two <b>bold</b> three</p>',
    );

    expect(opened(seen), ['a', 'img', 'span', 'p', 'br', 'b']);
    expect(seen, contains('open img {"src":"c.jpg"}'));
    expect(seen, contains('open span {"class":"title"}'));
    expect(seen, containsAllInOrder(['text one', 'text two', 'text bold']));
    // Void elements are closed at once, as htmlparser2 does.
    expect(seen, containsAllInOrder(['open img {"src":"c.jpg"}', 'close img']));
    expect(seen.where((e) => e == 'close br'), hasLength(1));
  });

  test('entities are decoded in text and attributes', () {
    final seen = events(
      '<h3 title="A &amp; B">The Hero&#8217;s Return &amp; More&#x21;</h3>'
      '<a href="/s?a=1&amp;b=2">x</a>',
    );

    expect(seen, contains('text The Hero’s Return & More!'));
    expect(seen, contains('open h3 {"title":"A & B"}'));
    expect(seen, contains('open a {"href":"/s?a=1&b=2"}'));
  });

  test('decodeEntities: false keeps them', () {
    final seen = events(
      '<h3>Tom &amp; Jerry</h3>',
      parserOptions: '{decodeEntities: false}',
    );

    expect(seen, contains('text Tom &amp; Jerry'));
  });
}
