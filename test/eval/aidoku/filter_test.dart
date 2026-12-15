import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/aidoku/aidoku_ext_dart.dart';
import 'package:mangayomi/src/rust/api/aidoku_wasm.dart' as rust;

void main() {
  group('a multi-select in filters.json', () {
    // Aidoku names the defaults defaultIncluded and defaultExcluded; only
    // 'default' was read, so a source's default selections were dropped.
    test('keeps its included and excluded defaults', () {
      final filter = Filter.fromJson({
        'type': 'multi-select',
        'id': 'genre',
        'options': ['Action', 'Adult'],
        'canExclude': true,
        'defaultIncluded': ['Action'],
        'defaultExcluded': ['Adult'],
      });

      final config = filter.config as FilterTypeMultiSelect;
      expect(config.filter.defaultIncluded, ['Action']);
      expect(config.filter.defaultExcluded, ['Adult']);
    });

    test("still reads included defaults written under 'default'", () {
      final filter = Filter.fromJson({
        'type': 'multi-select',
        'options': ['Action'],
        'default': ['Action'],
      });

      final config = filter.config as FilterTypeMultiSelect;
      expect(config.filter.defaultIncluded, ['Action']);
      expect(config.filter.defaultExcluded, isNull);
    });
  });

  group('a filter from get_filters', () {
    // The bridge carries a note's text in defaultValue, not in its title.
    test('a note shows its text', () {
      final filter = AidokuRustRunner.mapFilter(
        const rust.AidokuFilter(
          id: 'note',
          kind: 'note',
          options: [],
          defaultValue: 'Search ignores filters',
        ),
      );

      expect((filter.config as FilterTypeNote).text, 'Search ignores filters');
    });

    test("a check's name is not read as its default", () {
      final filter = AidokuRustRunner.mapFilter(
        const rust.AidokuFilter(
          id: 'completed',
          title: 'Completed',
          kind: 'check',
          options: [],
          defaultValue: 'Only completed',
        ),
      );

      final config = filter.config as FilterTypeCheck;
      expect(config.name, 'Only completed');
      expect(config.defaultValue, isNull);
    });

    test('a range is not shown as a note', () {
      final filter = AidokuRustRunner.mapFilter(
        const rust.AidokuFilter(
          id: 'year',
          title: 'Year',
          kind: 'range',
          options: [],
        ),
      );

      expect(filter.config, isA<FilterTypeRange>());
    });
  });
}
