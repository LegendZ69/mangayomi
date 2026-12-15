import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/settings.dart';

/// Restore and sync both read settings back from decoded JSON, where every
/// list is a List<dynamic>. The source filters were assigned as is, so any
/// backup or sync payload with one set failed with "type 'List<dynamic>' is
/// not a subtype of type 'List<String>?'" (#1055).
Settings roundTrip(Settings settings) => Settings.fromJson(
  jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
);

void main() {
  test('library source filters survive a JSON round trip', () {
    final settings = Settings()
      ..libraryFilterMangasSourceIds = ['MangaDex', 'Comick']
      ..libraryFilterAnimeSourceIds = ['AnimePahe']
      ..libraryFilterNovelSourceIds = ['NovelBin'];

    final restored = roundTrip(settings);

    expect(restored.libraryFilterMangasSourceIds, ['MangaDex', 'Comick']);
    expect(restored.libraryFilterAnimeSourceIds, ['AnimePahe']);
    expect(restored.libraryFilterNovelSourceIds, ['NovelBin']);
  });

  test('unset source filters stay unset', () {
    final restored = roundTrip(Settings());

    expect(restored.libraryFilterMangasSourceIds, isNull);
    expect(restored.libraryFilterAnimeSourceIds, isNull);
    expect(restored.libraryFilterNovelSourceIds, isNull);
  });

  test('full-screen reading and the novel grid size survive a round trip', () {
    final restored = roundTrip(
      Settings()
        ..fullScreenReader = false
        ..novelGridSize = 4,
    );

    expect(restored.fullScreenReader, isFalse);
    expect(restored.novelGridSize, 4);
  });

  test('update repository, branch, channel, and commit fields survive a round trip', () {
    final restored = roundTrip(
      Settings()
        ..updateRepository = 'LegendZ69/mangayomi'
        ..updateBranch = 'better-mangayomi'
        ..updateChannel = 2
        ..installedCommitSha = '50df5bcb6bf2a645714b7ab2a036c8778b01eb39'
        ..installedCommitVersion = '0.9.96'
        ..dismissedCommitSha = 'abcdef1234567',
    );

    expect(restored.updateRepository, 'LegendZ69/mangayomi');
    expect(restored.updateBranch, 'better-mangayomi');
    expect(restored.updateChannel, 2);
    expect(restored.installedCommitSha, '50df5bcb6bf2a645714b7ab2a036c8778b01eb39');
    expect(restored.installedCommitVersion, '0.9.96');
    expect(restored.dismissedCommitSha, 'abcdef1234567');
  });

  // Restore and sync replace the whole settings row with the parsed one, so
  // a key toJson writes and fromJson skips is reset by every restore.
  test('every key toJson writes is read back', () {
    final settings = Settings();

    // Compared as decoded maps so a failure names the key that was dropped.
    expect(
      jsonDecode(jsonEncode(roundTrip(settings).toJson())),
      jsonDecode(jsonEncode(settings.toJson())),
    );
  });

  // Rows written before defaultPlayBackSpeed existed hold null, and a whole
  // number arrives as an int: the int cast threw on null and aborted the
  // restore or the sync page.
  test('nullable and whole-number doubles parse', () {
    final json =
        jsonDecode(jsonEncode(Settings().toJson())) as Map<String, dynamic>
          ..['defaultPlayBackSpeed'] = null
          ..['flexColorSchemeBlendLevel'] = null
          ..['playerVolume'] = 100
          ..['playerBrightness'] = 1;

    final restored = Settings.fromJson(json);

    expect(restored.defaultPlayBackSpeed, isNull);
    expect(restored.flexColorSchemeBlendLevel, 10.0);
    expect(restored.playerVolume, 100.0);
    expect(restored.playerBrightness, 1.0);
  });

  test('whole-number playback speed and blend level parse as doubles', () {
    final json =
        jsonDecode(jsonEncode(Settings().toJson())) as Map<String, dynamic>
          ..['defaultPlayBackSpeed'] = 2
          ..['flexColorSchemeBlendLevel'] = 15;

    final restored = Settings.fromJson(json);

    expect(restored.defaultPlayBackSpeed, 2.0);
    expect(restored.flexColorSchemeBlendLevel, 15.0);
  });
}
