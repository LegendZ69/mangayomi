import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/detail/library_category_label.dart';

Category _category(int id, String name, {int? pos, bool hide = false}) =>
    Category(
      id: id,
      name: name,
      forItemType: ItemType.manga,
      pos: pos,
      hide: hide,
    );

void main() {
  final all = [
    _category(1, 'To buy', pos: 2),
    _category(2, 'Reading', pos: 0),
    _category(3, 'Favourites', pos: 1),
  ];

  test('a series filed nowhere names nothing', () {
    expect(libraryCategoryNames(null, all), isEmpty);
    expect(libraryCategoryNames(const [], all), isEmpty);
  });

  test('names come in the library\'s tab order, not the row\'s', () {
    expect(libraryCategoryNames([1, 3, 2], all), [
      'Reading',
      'Favourites',
      'To buy',
    ]);
  });

  test('a category deleted since is dropped', () {
    expect(libraryCategoryNames([2, 99], all), ['Reading']);
    expect(libraryCategoryNames([99], all), isEmpty);
  });

  test('ties in position keep the order the library lists them in', () {
    final tied = [_category(5, 'B'), _category(4, 'A')];
    expect(libraryCategoryNames([5, 4], tied), ['A', 'B']);
  });

  test('the tooltip says it is in the library, and where', () {
    expect(libraryCategoryTooltip('In library', const []), isNull);
    expect(
      libraryCategoryTooltip('In library', ['Reading']),
      'In library: Reading',
    );
    expect(
      libraryCategoryTooltip('In library', ['Reading', 'Favourites']),
      'In library: Reading, Favourites',
    );
  });

  test('a hidden category is named: it is why no tab shows the series', () {
    final withHidden = [...all, _category(6, 'Archive', pos: 3, hide: true)];
    expect(libraryCategoryNames([6], withHidden), ['Archive']);
  });
}
