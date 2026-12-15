import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_search.dart';
import 'package:mangayomi/modules/manga/detail/providers/track_state_providers.dart';
import 'package:mangayomi/modules/manga/detail/widgets/tracker_search_widget.dart';

/// One reply per query, completed by the test in any order.
final _replies = <String, Completer<List<TrackSearch>?>>{};

class _FakeTrackState extends TrackState {
  @override
  Future<List<TrackSearch>?> search(String query) =>
      (_replies[query] = Completer<List<TrackSearch>?>()).future;
}

void main() {
  // The sheet searched the long source title first; a shorter title
  // submitted meanwhile could come back before it, and the late reply then
  // replaced its results.
  testWidgets('a late reply does not replace a newer search', (tester) async {
    _replies.clear();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [trackStateProvider.overrideWith2((_) => _FakeTrackState())],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TrackerWidgetSearch(
              itemType: ItemType.manga,
              track: Track(
                title: 'A long source title',
                syncId: 2,
                status: TrackStatus.reading,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_replies.keys, ['A long source title']);

    await tester.enterText(find.byType(TextField), 'Short');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();

    _replies['Short']!.complete([TrackSearch(title: 'Short match')]);
    await tester.pump();
    _replies['A long source title']!.complete([
      TrackSearch(title: 'Old match'),
    ]);
    await tester.pump();

    expect(find.text('Short match'), findsOneWidget);
    expect(find.text('Old match'), findsNothing);
  });
}
