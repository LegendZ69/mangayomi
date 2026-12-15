import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/aidoku/aidoku_ext_dart.dart' as aidoku;
import 'package:mangayomi/eval/aidoku/service.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';

/// The engine hands numbers over as f32s, widened on the way.
double f32(double v) => (Float32List(1)..[0] = v)[0];

void main() {
  group('Aidoku chapter names', () {
    aidoku.Chapter chapter({String? title, double? number, double? volume}) =>
        aidoku.Chapter(
          key: 'k',
          title: title,
          chapterNumber: number == null ? null : f32(number),
          volumeNumber: volume == null ? null : f32(volume),
        );

    test('a number without a title has no float noise', () {
      expect(aidokuChapterName(chapter(number: 10.1)), 'Chapter 10.1');
      expect(aidokuChapterName(chapter(number: 12)), 'Chapter 12');
      // round() throws on these; the name must not fail the detail load.
      expect(
        aidokuChapterName(aidoku.Chapter(key: 'k', chapterNumber: double.nan)),
        'Chapter NaN',
      );
    });

    test('an empty title is no title', () {
      expect(aidokuChapterName(chapter(title: '', number: 5)), 'Chapter 5');
      expect(aidokuChapterName(chapter(title: '  ', number: 5)), 'Chapter 5');
    });

    test('a title keeps the volume and chapter numbers in front of it', () {
      expect(
        aidokuChapterName(chapter(title: 'Romance Dawn', number: 1, volume: 1)),
        'Vol.1 Ch.1 - Romance Dawn',
      );
      expect(
        aidokuChapterName(chapter(title: 'Romance Dawn', number: 1)),
        'Ch.1 - Romance Dawn',
      );
      expect(aidokuChapterName(chapter(volume: 3)), 'Vol.3');
      expect(aidokuChapterName(chapter(title: 'Prologue')), 'Prologue');
    });

    test('chapters sharing a title are told apart, by number too', () {
      final a = aidokuChapterName(chapter(title: 'Extra', number: 3));
      final b = aidokuChapterName(chapter(title: 'Extra', number: 4));
      expect(a, isNot(b));

      final recognition = ChapterRecognition();
      expect(recognition.parseChapterNumber('Some Manga', a), 3);
      expect(
        recognition
            .rawSeasonAndNumber(
              'Some Manga',
              aidokuChapterName(chapter(title: 'Romance Dawn', number: 10.5)),
            )
            .$2,
        10.5,
      );
    });
  });

  group('Aidoku web address', () {
    final aidokuSource = Source(baseUrl: 'https://site.example')
      ..sourceCodeLanguage = SourceCodeLanguage.aidoku;

    test("an entry opens its own page, not the key's path", () {
      expect(
        aidokuWebUrl(aidokuSource, 'https://site.example/title/1|1'),
        'https://site.example/title/1',
      );
    });

    test("a chapter opens its page, else its manga's", () {
      expect(
        aidokuWebUrl(
          aidokuSource,
          'https://site.example/chapter/9|9|1|https://site.example/title/1',
        ),
        'https://site.example/chapter/9',
      );
      expect(
        aidokuWebUrl(aidokuSource, '|9|1|https://site.example/title/1'),
        'https://site.example/title/1',
      );
    });

    test('a link without an address opens the site', () {
      expect(aidokuWebUrl(aidokuSource, '|abc'), 'https://site.example');
    });

    test('other sources keep their own way', () {
      final js = Source(baseUrl: 'https://site.example')
        ..sourceCodeLanguage = SourceCodeLanguage.javascript;
      expect(aidokuWebUrl(js, '/title/1'), isNull);
    });
  });
}
