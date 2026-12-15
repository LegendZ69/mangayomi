import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';

/// Reported after updating 0.8.6 -> 0.8.9: whole seasons disappearing.
///
/// On AniWorld, "Clevatess" has season 1 with 12 episodes and season 2 with 8,
/// and only season 1 survived a library update. "Code Geass" has 12 films plus
/// 25 episodes in each of two seasons, and only season 2 survived.
///
/// Both are the same fault. The key deciding whether two chapters are the same
/// chapter was built from the episode number alone, so season 2 episode 1 was
/// season 1 episode 1, and whichever arrived second was skipped before it
/// reached the library. Which half survives depends only on the order the
/// source lists them in, which is why two shows lost opposite halves.
void main() {
  final recognition = ChapterRecognition();

  String? identity(String show, String name, [String? scanlator]) =>
      recognition.chapterIdentityKey(show, name, scanlator);

  group('a season is part of a chapter identity', () {
    test('the same episode number in two seasons is two chapters', () {
      expect(
        identity('Clevatess', 'Staffel 1 Folge 1'),
        isNot(identity('Clevatess', 'Staffel 2 Folge 1')),
      );
    });

    test('a shorter second season survives the first', () {
      // Clevatess: 12 then 8. The 8 collided and vanished.
      final keys = <String?>{
        for (var e = 1; e <= 12; e++)
          identity('Clevatess', 'Staffel 1 Folge $e'),
        for (var e = 1; e <= 8; e++)
          identity('Clevatess', 'Staffel 2 Folge $e'),
      };
      expect(keys, hasLength(20));
    });

    test('two full seasons of the same length both survive', () {
      // Code Geass: 25 and 25. One of them vanished entirely.
      final keys = <String?>{
        for (var e = 1; e <= 25; e++)
          identity('Code Geass', 'Season 1 Episode $e'),
        for (var e = 1; e <= 25; e++)
          identity('Code Geass', 'Season 2 Episode $e'),
      };
      expect(keys, hasLength(50));
    });

    test('de-duplication within one season still works', () {
      // Or this trades one bug for another.
      expect(
        identity('Clevatess', 'Staffel 1 Folge 3'),
        identity('Clevatess', 'Staffel 1 Folge 3'),
      );
    });
  });

  group('Spanish season and episode names', () {
    // Cuevana names episodes "T1 - Episodio 3". Neither word was recognised,
    // so the first bare number, the season, became the episode: every
    // episode of a season was episode 1 and all but one were dropped. Loki
    // showed two episodes, one per season.
    (int, double?) parsed(String name) =>
        recognition.rawSeasonAndNumber('Loki', name);

    test('"T" is a season and "Episodio" an episode', () {
      expect(parsed('T1 - Episodio 3'), (1, 3.0));
      expect(parsed('T2 - Episodio 6'), (2, 6.0));
    });

    test('two seasons of Loki keep all their episodes', () {
      final keys = <String?>{
        for (var e = 1; e <= 6; e++) identity('Loki', 'T1 - Episodio $e'),
        for (var e = 1; e <= 6; e++) identity('Loki', 'T2 - Episodio $e'),
      };
      expect(keys, hasLength(12));
    });

    test('words merely containing a "t" are not seasons', () {
      expect(parsed('Part 2'), (0, 2.0));
      expect(parsed('Chapter 12'), (0, 12.0));
    });
  });

  group('the episode number alone is not the chapter either', () {
    // The episode is the first number left once volume markers are stripped,
    // so each pair below shared one key: on a fetch one of the two was
    // dropped, and on a library update consolidation deleted it.
    for (final (show, a, b) in [
      ('Mushoku', 'Vol.1 Ch.1', 'Vol.2 Ch.1'),
      ('Mushoku', 'Volume 1 Chapter 1', 'Volume 2 Chapter 1'),
      ('One Piece', 'Chapter 10 - Part 1', 'Chapter 10 - Part 2'),
      ('One Piece', 'Chapter 10 (1)', 'Chapter 10 (2)'),
      ('Wandering Inn', 'Book 1, Chapter 1', 'Book 1, Chapter 2'),
      ('Code Geass', 'Episode 1', 'OVA 1'),
      ('Code Geass', 'Episode 1', 'Special 1'),
      ('Friends', '1x01', '1x02'),
    ]) {
      test('"$a" and "$b" are two chapters', () {
        expect(identity(show, a), isNot(identity(show, b)));
        expect(identity(show, a, 'A'), isNot(identity(show, b, 'A')));
      });
    }

    test('a whole book of chapters keeps every chapter', () {
      final keys = <String?>{
        for (var c = 1; c <= 20; c++)
          identity('Wandering Inn', 'Book 2, Chapter $c'),
      };
      expect(keys, hasLength(20));
    });

    test('the same name is still the same chapter', () {
      expect(
        identity('Mushoku', 'Vol.2 Ch.1'),
        identity('Mushoku', 'Vol.2 Ch.1'),
      );
      // Punctuation and words alone do not make a different chapter.
      expect(
        identity('One Piece', 'Chapter 1'),
        identity('One Piece', 'Chapter 1 revised'),
      );
    });
  });

  group('the parts of a story are chapters of their own', () {
    // Piccoma's 実録怪談集 鳥肌口碑: every story comes in parts, and keyed on
    // the story number alone a refresh kept one part of each, 8 of 24.
    const show = '実録怪談集 鳥肌口碑';

    test('every part of a story keeps its own identity', () {
      final names = [
        '第1譚 自動描画(1)',
        '第1譚 自動描画(2)',
        '第1譚 自動描画(3)',
        '➡️ 第2譚 嫌われて(1)',
        '➡️ 第2譚 嫌われて(2)',
        '🔒 (Preview) (1)',
      ];
      expect({for (final n in names) identity(show, n, '')}, hasLength(6));
    });

    test('a changed lock mark is still the same part', () {
      expect(
        identity(show, '🔒 第6譚 絵(2)', ''),
        identity(show, '➡️ 第6譚 絵(2)', ''),
      );
    });

    test('the numbers of a part are read in order', () {
      expect(recognition.numbersIn(show, '➡️ 第2譚 嫌われて(4)'), [2, 4]);
      expect(recognition.numbersIn(show, 'Chapter 10 - Part 2'), [10, 2]);
    });

    test('Japanese part words, circled/full-width/kanji/Roman/letter parts keep distinct identities', () {
      for (final (series, names) in [
        ('※必ず背後にご注意ください', ['#007 階下の物音 前編', '#007 階下の物音 後編']),
        ('裏道不動産', ['💴 第2話 【見栄】ペアローン夫婦の事例（前編）', '💴 第2話 【見栄】ペアローン夫婦の事例（後編）']),
        (
          '裏道不動産',
          [
            '💴 第4話  【縁】一等地マンション持分売買の事例①',
            '💴 第4話  【縁】一等地マンション持分売買の事例②',
            '💴 第4話  【縁】一等地マンション持分売買の事例③',
            '💴 第4話  【縁】一等地マンション持分売買の事例④',
          ],
        ),
        ('撮ってはいけない家', ['【第2話①】怖い部屋', '【第2話②】涙の夢']),
        ('Series', ['第1話 前編', '第1話 中編', '第1話 後編', '第1話 完結編']),
        ('Series', ['第1話（上）', '第1話（中）', '第1話（下）']),
        ('Series', ['第1話 上', '第1話 中', '第1話 下']),
        ('Series', ['1화 전편', '1화 중편', '1화 후편']),
        ('Series', ['第１話（１）', '第１話（２）', '第１話（３）']),
        ('Series', ['第１．１話', '第１．２話', '第１．３話']),
        ('Series', ['第1話 其の一', '第1話 其の二', '第1話 其の三']),
        ('Series', ['第1話Ⅰ', '第1話Ⅱ', '第1話Ⅲ']),
        ('Series', ['Chapter 1 - I', 'Chapter 1 - II', 'Chapter 1 - III']),
        (
          'Series',
          ['Chapter 1 Part A', 'Chapter 1 Part B', 'Chapter 1 Part C'],
        ),
        ('Series', ['Chapter 1 (a)', 'Chapter 1 (b)', 'Chapter 1 (c)']),
        ('Series', ['Chapter 1a', 'Chapter 1b', 'Chapter 1j', 'Chapter 1k']),
        (
          'Series',
          ['Chapter 1.1', 'Chapter 1.2', 'Chapter 1.3', 'Chapter 1.10'],
        ),
        ('Series', ['Chapter 1-1', 'Chapter 1-2', 'Chapter 1-10']),
        ('Series', ['第1話', '第1話 番外編', '第1話 特別編', '第1話 おまけ']),
      ]) {
        final keys = {for (final n in names) identity(series, n, '')};
        expect(keys, hasLength(names.length), reason: 'Failed for $names');
        expect(keys, isNot(contains(null)), reason: 'Null key for $names');
      }
    });

    test(
      'lock icon changes and harmless title words stay the same chapter',
      () {
        expect(
          identity('※必ず背後にご注意ください', '💴 #007 階下の物音 後編', ''),
          identity('※必ず背後にご注意ください', '#007 階下の物音 後編', ''),
        );
        expect(
          identity('One Piece', 'Chapter 1'),
          identity('One Piece', 'Chapter 1: A New Beginning'),
        );
        expect(
          identity('One Piece', 'Chapter 1'),
          identity('One Piece', 'Chapter 1 - I Am Here'),
        );
        expect(
          identity('One Piece', 'Chapter 1'),
          identity('One Piece', 'Chapter 1: Plan B'),
        );
        expect(
          identity('One Piece', 'Chapter 01'),
          identity('One Piece', 'Chapter 1.0'),
        );
        // CJK characters inside words (山の中, 階下の物音, 値上げ, 一等地) are not part markers.
        expect(
          identity('誰そ彼、陽炎。', '💴 第25話　山の中', ''),
          identity('誰そ彼、陽炎。', '第25話', ''),
        );
        expect(identity('Yの怪談帖', '💴 第肆談', ''), identity('Yの怪談帖', '第4談', ''));
      },
    );
  });

  group('what the key refuses to answer', () {
    test('a name with no number is not an identity', () {
      // Otherwise every Special is the same chapter as every other one, which
      // is the same bug in a different shape.
      expect(identity('Code Geass', 'Special'), isNull);
      expect(identity('Code Geass', 'Prologue'), isNull);
    });

    test('decimal chapters stay apart', () {
      expect(
        identity('One Piece', 'Chapter 12'),
        isNot(identity('One Piece', 'Chapter 12.5')),
      );
    });

    test('the scanlator separates releases, and is optional', () {
      expect(
        identity('One Piece', 'Chapter 12', 'A'),
        isNot(identity('One Piece', 'Chapter 12', 'B')),
      );
      // Omitted when deciding whether read state carries over: the same
      // episode from another group is still that episode.
      expect(
        identity('One Piece', 'Chapter 12'),
        identity('One Piece', 'Chapter 12'),
      );
    });
  });
}
