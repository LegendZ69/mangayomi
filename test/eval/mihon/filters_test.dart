import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/model/filter.dart';

import 'fixture_service.dart';

/// What the search posts as `filterList`, in the shapes the extension server
/// reads back (MihonInvoker.convertFilterList).
void main() {
  Future<List<dynamic>> posted(List<dynamic> filters) async {
    final service = FixtureMihonService(
      (_) => {'mangas': [], 'hasNextPage': false},
    );
    addTearDown(service.client.close);
    await service.search('', 1, filters);
    return service.requests.single['filterList'] as List<dynamic>;
  }

  // A checkbox or tri-state that sits directly in the filter list, outside
  // any group, was dropped: ticking it searched with the extension's default.
  test('a checkbox outside a group is sent', () async {
    expect(
      await posted([
        CheckBoxFilter(null, 'Completed', 'Completed', null, state: true),
      ]),
      [
        {
          'name': 'Completed',
          'stateList': [
            {
              'name': 'Completed',
              'stateBoolean': true,
              'type': 'CheckBoxFilter',
            },
          ],
          'type': 'CheckBoxFilter',
        },
      ],
    );
  });

  test('a tri-state outside a group is sent', () async {
    expect(
      await posted([TriStateFilter(null, 'Adult', 'Adult', null, state: 2)]),
      [
        {'name': 'Adult', 'stateInt': 2, 'type': 'TriStateFilter'},
      ],
    );
  });

  test('a select inside a group is sent with its siblings', () async {
    expect(
      await posted([
        GroupFilter('GenresFilter', 'Genres', [
          CheckBoxFilter(null, 'Action', 'Action', null, state: true),
          TriStateFilter(null, 'Drama', 'Drama', null, state: 1),
          SelectFilter('ModeFilter', 'Mode', 1, [], 'SelectFilter'),
        ], 'GroupFilter'),
      ]),
      [
        {
          'name': 'Genres',
          'stateList': [
            {'name': 'Action', 'stateBoolean': true, 'type': 'CheckBoxFilter'},
            {'name': 'Drama', 'stateInt': 1, 'type': 'TriStateFilter'},
            {'name': 'Mode', 'stateInt': 1, 'type': 'SelectFilter'},
          ],
          'type': 'GroupFilter',
        },
      ],
    );
  });

  test('the shapes that were already sent are unchanged', () async {
    expect(
      await posted([
        HeaderFilter('Note', 'NoteFilter'),
        TextFilter('AuthorFilter', 'Author', null, state: 'someone'),
        SelectFilter('StatusFilter', 'Status', 2, [], 'SelectFilter'),
        SortFilter(
          'SortFilter',
          'Sort',
          SortState(1, true, null),
          [],
          'SortFilter',
        ),
      ]),
      [
        {'name': 'Author', 'stateString': 'someone', 'type': 'TextFilter'},
        {'name': 'Status', 'stateInt': 2, 'type': 'SelectFilter'},
        {
          'name': 'Sort',
          'stateSort': {'ascending': true, 'index': 1},
          'type': 'SortFilter',
        },
      ],
    );
  });
}
