import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/trackers/anilist.dart';

/// An AniList entry without a start or finish date is stored as 0, what the
/// tracker card and the other trackers read as unset, and is sent back as no
/// date. Local 1970-01-01, which older versions stored, is 0 only in UTC.
void main() {
  final anilist = Anilist();
  const noDate = {'year': null, 'month': null, 'day': null};

  test('a missing date is stored as 0', () {
    expect(anilist.parseDate({'completedAt': noDate}, 'completedAt'), 0);
    expect(anilist.parseDate({'startedAt': null}, 'startedAt'), 0);
  });

  test('a date that is set is kept', () {
    final millis = anilist.parseDate({
      'startedAt': {'year': 2024, 'month': 3, 'day': 9},
    }, 'startedAt');
    expect(anilist.createDate(millis), {'year': 2024, 'month': 3, 'day': 9});
  });

  test('no date, and the old 1970 placeholder, are sent as none', () {
    expect(anilist.createDate(0), noDate);
    expect(anilist.createDate(-3600000), noDate);
    // Stored in New York and synced to a device in another zone.
    expect(anilist.createDate(18000000), noDate);
    expect(
      anilist.createDate(DateTime(1970, 01, 01).millisecondsSinceEpoch),
      noDate,
    );
  });
}
