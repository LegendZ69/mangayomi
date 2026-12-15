import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_search.dart';
import 'package:mangayomi/models/tracker_library_cache.dart';
import 'package:mangayomi/modules/tracker_library/tracker_library_section.dart';
import 'package:mangayomi/modules/tracker_library/tracker_section_screen.dart';
import 'package:mangayomi/modules/widgets/in_library_badge.dart';
import 'package:material_ui/material_ui.dart';

TrackLibrarySection _section(
  int syncId,
  Future<List<TrackSearch>?> Function() func, {
  String name = 'Continue reading',
  bool isSearch = false,
}) => TrackLibrarySection(
  name: name,
  syncId: syncId,
  func: func,
  isSearch: isSearch,
  // Nothing kept: what the shelf shows is what func answered.
  cache: false,
);

TrackSearch _entry(int mediaId, int syncId, String title) =>
    TrackSearch(mediaId: mediaId, syncId: syncId, title: title, summary: '');

Track _track(int syncId, int mediaId, {ItemType itemType = ItemType.manga}) =>
    Track(
      syncId: syncId,
      mediaId: mediaId,
      mangaId: 7,
      status: TrackStatus.reading,
      itemType: itemType,
    );

void main() {
  late Directory directory;

  setUpAll(() async {
    // The binding answers every request with a 400: step out of it for the
    // one download of the Isar core.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('tracker_section');
    isar = await Isar.open(
      [TrackSchema, TrackerLibraryCacheSchema],
      directory: directory.path,
      name: 'tracker_section_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  // Isar's answers arrive on real time, outside the test's fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  Future<void> pump(WidgetTester tester, TrackLibrarySection section) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SizedBox(
          height: 260,
          // Keyed by name, as the tracker library keys its shelves.
          child: TrackerSectionScreen(
            key: ValueKey(section.name),
            section: section,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('a shelf of the same name on another tracker reads its tracks', (
    tester,
  ) async {
    isar.writeTxnSync(() => isar.tracks.putSync(_track(2, 42)));

    await pump(tester, _section(1, () async => [_entry(42, 1, 'Pluto')]));
    // MyAnimeList's 42 is another series than AniList's 42.
    expect(find.byType(InLibraryBadge), findsNothing);

    await pump(tester, _section(2, () async => [_entry(42, 2, 'Monster')]));
    expect(find.text('Monster'), findsOneWidget);
    expect(find.byType(InLibraryBadge), findsOneWidget);
  });

  testWidgets('a light novel on a manga shelf is in the library', (
    tester,
  ) async {
    isar.writeTxnSync(
      () => isar.tracks.putSync(_track(1, 42, itemType: ItemType.novel)),
    );

    await pump(tester, _section(1, () async => [_entry(42, 1, 'Spice')]));
    expect(find.byType(InLibraryBadge), findsOneWidget);
  });

  testWidgets('an earlier search answering last does not replace a later one', (
    tester,
  ) async {
    final naruto = Completer<List<TrackSearch>?>();
    final onePiece = Completer<List<TrackSearch>?>();

    await pump(
      tester,
      _section(1, () => naruto.future, name: 'Search results', isSearch: true),
    );
    await pump(
      tester,
      _section(
        1,
        () => onePiece.future,
        name: 'Search results',
        isSearch: true,
      ),
    );

    onePiece.complete([_entry(2, 1, 'One Piece')]);
    await settle(tester);
    naruto.complete([_entry(1, 1, 'Naruto')]);
    await settle(tester);

    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Naruto'), findsNothing);
  });
}
