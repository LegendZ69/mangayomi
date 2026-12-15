import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' show parse, parseFragment;
import 'package:mangayomi/eval/model/document.dart';
import 'package:mangayomi/utils/extensions/dom_extensions.dart';

void main() {
  List<String?> ids(List<Element>? elements) => [
    for (final e in elements!) e.id,
  ];

  group('select', () {
    test(':not excludes the elements that match its argument', () {
      final doc = parse('''
        <ul>
          <li id="1" class="a">1</li>
          <li id="2" class="a">2</li>
          <li id="3">3</li>
          <li id="4" class="a">4</li>
        </ul>''');
      expect(ids(doc.select('li:not(.a)')), ['3']);
      expect(ids(doc.select('li:not(.a):not(#3)')), isEmpty);
    });

    test(':not with a complex selector', () {
      final doc = parse(
        '''
        <ul><li id="v1"><ul><li id="c1"></li></ul></li><li id="v2"></li></ul>''',
      );
      expect(ids(doc.select('li:not(li li)')), ['v1', 'v2']);
      expect(ids(doc.select('li:not(ul > li > ul > li)')), ['v1', 'v2']);
    });

    test(':not with a descendant selector after it', () {
      final doc = parse('''
        <div id="k1" class="chapter"><a id="a1"></a></div>
        <div id="k2" class="chapter locked"><a id="a2"></a></div>
        <div id="k3" class="chapter locked"><a id="a3"></a></div>''');
      expect(ids(doc.select('div.chapter:not(.locked)')), ['k1']);
      expect(ids(doc.select('div.chapter:not(.locked) a')), ['a1']);
    });

    test(':has keeps only the elements that contain a match', () {
      final doc = parse('''
        <div id="solo"></div>
        <div id="outer"><div id="inner"></div></div>
        <p id="p1"><span></span></p>
        <p id="p2"><b><span></span></b></p>''');
      expect(ids(doc.select('div:has(div)')), ['outer']);
      expect(ids(doc.select('p:has(> span)')), ['p1']);
      expect(ids(doc.select('p:has(span)')), ['p1', 'p2']);
    });

    test('matches nested inside other matches are returned', () {
      final doc = parse(
        '''
        <ul id="vols">
          <li id="v1">Vol 1<ul><li id="c1"></li><li id="c2"></li></ul></li>
          <li id="v2">Vol 2<ul><li id="c3"></li></ul></li>
        </ul>
        <table><tr><td id="t1"><table><tr><td id="t2"></td></tr></table></td></tr></table>''',
      );
      for (final selector in ['li', 'ul#vols li', 'ul#vols > li', 'td', 'ul']) {
        expect(
          ids(doc.select(selector)),
          ids(doc.querySelectorAll(selector)),
          reason: selector,
        );
      }
      expect(ids(doc.select('li')), ['v1', 'c1', 'c2', 'v2', 'c3']);
      expect(doc.selectFirst('ul#vols li li')?.id, 'c1');
    });

    test('results come in document order', () {
      final doc = parse('''
        <div id="o"><div id="i"><p id="p1"></p></div><p id="p2"></p></div>
        <h2 id="h2"></h2><h1 id="h1"></h1>''');
      expect(ids(doc.select('div > p')), ['p1', 'p2']);
      expect(ids(doc.select('h1, h2')), ['h2', 'h1']);
      expect(doc.selectFirst('h1, h2')?.id, 'h2');
    });

    test('sibling combinators', () {
      final doc = parse('''
        <ul><li id="1" class="x"></li><li id="2"></li><li id="3"></li></ul>''');
      expect(ids(doc.select('li.x + li')), ['2']);
      expect(ids(doc.select('li.x ~ li')), ['2', '3']);
      // Led by a sibling combinator, from an element: the siblings after it.
      final li = doc.selectFirst('li.x')!;
      expect(ids(li.select('+ li')), ['2']);
      expect(ids(li.select('~ li')), ['2', '3']);
    });

    test('works on an element without a parent element', () {
      final doc = parse('<ul><li id="1"></li><li id="2"></li></ul>');
      expect(ids(doc.documentElement!.select('li')), ['1', '2']);
      expect(doc.documentElement!.selectFirst('li')?.id, '1');
      final root = parseFragment('<div><a id="x"></a></div>').children.single;
      expect(ids(root.select('a')), ['x']);
      expect(root.selectFirst('a')?.id, 'x');
    });

    test('an element only searches inside itself', () {
      final doc = parse('<div id="a"><p id="1"></p></div><p id="2"></p>');
      final div = doc.selectFirst('#a')!;
      expect(ids(div.select('p')), ['1']);
      expect(ids(div.select('> p')), ['1']);
      expect(div.select('div'), isEmpty);
    });
  });

  group('xpath', () {
    test('a single match is returned', () {
      final doc = parse('<h1>Title</h1><div><a href="/x">t</a></div>');
      expect(doc.xpath('//h1/text()'), ['Title']);
      expect(doc.xpath('//a/@href'), ['/x']);
      expect(doc.body!.xpath('//a/@href'), ['/x']);
      expect(MDocument(doc).xpath('//a/@href'), ['/x']);
    });

    test('several matches, some without the attribute', () {
      final doc = parse('''
        <ul><li class=" a ">1</li><li>2</li><li class="b">3</li></ul>''');
      expect(doc.xpath('//li/@class'), ['a', 'b']);
      expect(doc.body!.xpath('//li/@class'), ['a', 'b']);
    });

    test('no match gives an empty list', () {
      final doc = parse('<p></p>');
      expect(doc.xpath('//a/@href'), isEmpty);
      expect(doc.body!.xpath('//a/@href'), isEmpty);
    });
  });
}
