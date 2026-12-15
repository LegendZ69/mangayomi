import 'dart:async';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/modules/manga/detail/widgets/tracker_widget.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/services/trackers/myanimelist.dart';
import 'package:material_ui/material_ui.dart';
import 'package:numberpicker/numberpicker.dart';
import 'package:shiori/shiori.dart';

/// What the tracker answers, when the test says so.
class _Answers {
  Completer<Track?>? find;
  Completer<Track>? update;
  Object? updateError;
  final updated = <Track>[];
}

class _FakeTracker extends MyAnimeList {
  _FakeTracker(this.answers);
  final _Answers answers;

  @override
  Future<Track?> findLibItem(Track track, bool isManga) async {
    final answer = await (answers.find?.future ?? Future.value(null));
    // As the real trackers do: the track it is given, filled in.
    if (answer == null) return null;
    return track..lastChapterRead = answer.lastChapterRead;
  }

  @override
  Future<Track> update(Track track, bool isManga) async {
    if (answers.updateError != null) throw answers.updateError!;
    answers.updated.add(Track.fromJson(track.toJson()));
    return answers.update?.future ?? track;
  }

  @override
  List<TrackStatus> statusList(bool isManga) => TrackStatus.values;
}

/// The database, as far as the card writes to it.
class _FakeTracks extends Tracks {
  _FakeTracks(this.saved);
  final List<Track> saved;

  @override
  TrackPreference? build({required int? syncId}) => null;

  @override
  void updateTrackManga(Track track, ItemType itemType) =>
      saved.add(Track.fromJson(track.toJson()));
}

void main() {
  late _Answers answers;
  late List<Track> saved;
  late ValueNotifier<bool> shown;

  setUp(() {
    answers = _Answers();
    saved = [];
    shown = ValueNotifier(true);
  });

  Track track({int read = 3, int total = 10}) => Track(
    mangaId: 1,
    syncId: 1,
    mediaId: 7,
    title: 'Series',
    status: TrackStatus.reading,
    lastChapterRead: read,
    totalChapter: total,
    score: 0,
  );

  Future<Track> pumpCard(WidgetTester tester, Track track) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          myAnimeListProvider.overrideWith2((_) => _FakeTracker(answers)),
          tracksProvider.overrideWith2((_) => _FakeTracks(saved)),
        ],
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.light,
            colors: FlexColor.schemesList[2].light,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          builder: BotToastInit(),
          navigatorObservers: [BotToastNavigatorObserver()],
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: ValueListenableBuilder(
                valueListenable: shown,
                // The tracking sheet, open or closed.
                builder: (_, shown, _) => shown
                    ? TrackerWidget(
                        itemType: ItemType.manga,
                        syncId: 1,
                        trackRes: track,
                        mangaId: 1,
                        hide: true,
                      )
                    : const SizedBox(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return track;
  }

  testWidgets('an edit is written down when the sheet is closed before the '
      'tracker answers', (tester) async {
    answers.update = Completer();
    final card = await pumpCard(tester, track());
    await tester.tap(find.byTooltip('One more'));
    await tester.pump();

    shown.value = false;
    await tester.pump();
    answers.update!.complete(card);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(saved.map((t) => t.lastChapterRead), [4]);
    expect(find.byType(ShioriToastCard), findsNothing);
  });

  testWidgets('a failed edit is not left on the card', (tester) async {
    answers.updateError = Exception('offline');
    final card = await pumpCard(tester, track());
    await tester.tap(find.byTooltip('One more'));
    await tester.pumpAndSettle();

    expect(saved, isEmpty);
    expect(card.lastChapterRead, 3);
    expect(find.text('3 / 10'), findsOneWidget);
    // Said, rather than quietly kept.
    expect(find.byType(ShioriToastCard), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the sync on open does not put back what an edit changed', (
    tester,
  ) async {
    answers.find = Completer();
    await pumpCard(tester, track());
    await tester.tap(find.byTooltip('One more'));
    await tester.pumpAndSettle();
    expect(saved.map((t) => t.lastChapterRead), [4]);

    // The tracker's answer to the read sent before the edit.
    answers.find!.complete(track(read: 3));
    await tester.pumpAndSettle();

    expect(saved.map((t) => t.lastChapterRead), [4]);
  });

  testWidgets('progress past the total opens at that progress', (tester) async {
    await pumpCard(tester, track(read: 139, total: 120));
    await tester.tap(find.text('139 / 120'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(tester.widget<NumberPicker>(find.byType(NumberPicker)).value, 139);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(answers.updated.single.lastChapterRead, 139);
  });

  testWidgets('a remote steps the progress and confirms it', (tester) async {
    await pumpCard(tester, track());
    await tester.tap(find.text('3 / 10'));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(tester.widget<NumberPicker>(find.byType(NumberPicker)).value, 5);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(NumberPicker), findsNothing);
    expect(answers.updated.single.lastChapterRead, 5);
  });
}
