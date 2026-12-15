import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/trackers/myanimelist.dart';

/// MyAnimeList lets the day, or the month and the day, of a list date be left
/// blank, and answers with `2021-05` or `2021`. That threw, after an update
/// had already reached MAL and for the whole "Continue reading" shelf.
void main() {
  test('a full date is read', () {
    expect(
      malListDate('2021-05-09'),
      DateTime(2021, 5, 9).millisecondsSinceEpoch,
    );
  });

  test('a partial date is unset, not an error', () {
    // Not the 1st: an update would write that back over the partial date.
    expect(malListDate('2021'), isNull);
    expect(malListDate('2021-05'), isNull);
  });

  test('no date, or one that is not a date, is unset', () {
    expect(malListDate(null), isNull);
    expect(malListDate(''), isNull);
    expect(malListDate('garbage'), isNull);
  });
}
