import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/models/manga.dart';

import 'library_app_bar_fixture.dart';

void main() {
  final en = AppLocalizationsEn();
  final library = [librarySeries(1, 'Alpha'), librarySeries(2, 'Beta')];

  testWidgets('a typed search is offered to every source', (tester) async {
    final searches = await pumpLibraryAppBar(
      tester,
      series: library,
      isSearch: true,
      text: ' frieren ',
      itemType: ItemType.anime,
    );
    await openLibraryMenu(tester);

    // First in the menu, above the updates.
    expect(
      tester.getTopLeft(find.text(en.search_all_sources)).dy,
      lessThan(tester.getTopLeft(find.text(en.update_library)).dy),
    );
    await tester.tap(find.text(en.search_all_sources));
    await tester.pumpAndSettle();

    expect(find.text('global search'), findsOneWidget);
    expect(searches.single, ('frieren', ItemType.anime));
  });

  testWidgets('not while the search field is empty', (tester) async {
    await pumpLibraryAppBar(tester, series: library, isSearch: true, text: ' ');
    await openLibraryMenu(tester);

    expect(find.text(en.update_library), findsOneWidget);
    expect(find.text(en.search_all_sources), findsNothing);
  });

  testWidgets('not outside a search', (tester) async {
    await pumpLibraryAppBar(tester, series: library);
    await openLibraryMenu(tester);

    expect(find.text(en.search_all_sources), findsNothing);
  });
}
