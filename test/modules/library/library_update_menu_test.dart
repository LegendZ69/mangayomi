import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/modules/library/widgets/library_app_bar.dart';

import 'library_app_bar_fixture.dart';

void main() {
  final en = AppLocalizationsEn();
  final library = [
    librarySeries(1, 'Loose'),
    librarySeries(2, 'Reading one', categories: [7]),
    librarySeries(3, 'In both', categories: [7, 8]),
    librarySeries(4, 'Elsewhere', categories: [8]),
    librarySeries(5, 'Scanned', local: true),
  ];
  List<String?> names(List list) => [for (final m in list) m.name as String?];

  group('libraryUpdateTargets', () {
    test('the uncategorised tab refreshes what has no category', () {
      expect(
        names(
          libraryUpdateTargets(library, categoryId: null, isCategory: true),
        ),
        ['Loose', 'Scanned'],
      );
    });

    test("a category's tab refreshes the series in it", () {
      expect(
        names(libraryUpdateTargets(library, categoryId: 7, isCategory: true)),
        ['Reading one', 'In both'],
      );
    });

    test('without tabs, every series', () {
      expect(
        libraryUpdateTargets(library, categoryId: null, isCategory: false),
        library,
      );
    });
  });

  test('the whole library leaves the local series out', () {
    expect(names(wholeLibraryUpdateTargets(library)), [
      'Loose',
      'Reading one',
      'In both',
      'Elsewhere',
    ]);
  });

  group('the menu', () {
    testWidgets('with tabs names the category, then offers the library', (
      tester,
    ) async {
      await pumpLibraryAppBar(
        tester,
        series: library,
        isCategory: true,
        categoryId: 7,
        categoryName: 'Reading',
      );
      await openLibraryMenu(tester);

      expect(find.text('Update “Reading”'), findsOneWidget);
      expect(find.text(en.update_library), findsOneWidget);
      // The category first, the whole library right under it.
      expect(
        tester.getTopLeft(find.text('Update “Reading”')).dy,
        lessThan(tester.getTopLeft(find.text(en.update_library)).dy),
      );
    });

    testWidgets('the uncategorised tab is named Default', (tester) async {
      await pumpLibraryAppBar(
        tester,
        series: library,
        isCategory: true,
        categoryName: en.default0,
      );
      await openLibraryMenu(tester);

      expect(find.text(en.update_category(en.default0)), findsOneWidget);
      expect(find.text(en.update_library), findsOneWidget);
    });

    testWidgets('without tabs keeps the single Update library', (tester) async {
      await pumpLibraryAppBar(tester, series: library);
      await openLibraryMenu(tester);

      expect(find.text(en.update_library), findsOneWidget);
      expect(find.textContaining('Update “'), findsNothing);
    });
  });
}
