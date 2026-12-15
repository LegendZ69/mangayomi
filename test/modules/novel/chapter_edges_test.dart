import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/utils/chapter_edges.dart';

void main() {
  group('isAtScrollEnd', () {
    test('at the end, and within the slack of it', () {
      expect(isAtScrollEnd(1000, 1000), isTrue);
      expect(isAtScrollEnd(998.5, 1000), isTrue);
    });

    test('before the end', () {
      expect(isAtScrollEnd(990, 1000), isFalse);
      expect(isAtScrollEnd(0, 1000), isFalse);
    });

    test('past the end, in the bounce', () {
      expect(isAtScrollEnd(1040, 1000), isTrue);
    });

    test('a chapter shorter than the screen is at its end', () {
      expect(isAtScrollEnd(0, 0), isTrue);
    });
  });

  group('pulledPastStart', () {
    test('a pull beyond the threshold counts', () {
      expect(pulledPastStart(-60, 0), isTrue);
    });

    test('the top itself and a small bounce do not', () {
      expect(pulledPastStart(0, 0), isFalse);
      expect(pulledPastStart(-20, 0), isFalse);
      expect(pulledPastStart(300, 0), isFalse);
    });
  });

  group('chapterEndPage', () {
    test('landing on the page after the last sets the end and keeps the '
        'last real page', () {
      expect(chapterEndPage(10, 10), (atEnd: true, page: 9));
    });

    test('going back clears it', () {
      expect(chapterEndPage(9, 10), (atEnd: false, page: 9));
      expect(chapterEndPage(0, 10), (atEnd: false, page: 0));
    });

    test('a one-page chapter', () {
      expect(chapterEndPage(1, 1), (atEnd: true, page: 0));
      expect(chapterEndPage(0, 1), (atEnd: false, page: 0));
    });
  });

  group('ChapterEndGate', () {
    late DateTime now;
    late ChapterEndGate gate;

    setUp(() {
      now = DateTime(2026, 1, 1, 12);
      gate = ChapterEndGate(clock: () => now);
    });

    test('refuses before the end is reached', () {
      expect(gate.canAdvance, isFalse);
      gate.update(atEnd: false);
      expect(gate.canAdvance, isFalse);
    });

    test('refuses before 500 ms at the end, accepts after', () {
      gate.update(atEnd: true);
      now = now.add(const Duration(milliseconds: 300));
      expect(gate.canAdvance, isFalse);
      now = now.add(const Duration(milliseconds: 200));
      expect(gate.canAdvance, isTrue);
    });

    test('another report of the end does not restart the wait', () {
      gate.update(atEnd: true);
      now = now.add(const Duration(milliseconds: 400));
      gate.update(atEnd: true);
      now = now.add(const Duration(milliseconds: 100));
      expect(gate.canAdvance, isTrue);
    });

    test('leaving the end resets it', () {
      gate.update(atEnd: true);
      now = now.add(const Duration(seconds: 2));
      gate.update(atEnd: false);
      expect(gate.canAdvance, isFalse);
      gate.update(atEnd: true);
      now = now.add(const Duration(milliseconds: 100));
      expect(gate.canAdvance, isFalse);
    });
  });
}
