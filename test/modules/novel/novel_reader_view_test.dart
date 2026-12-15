import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/novel_reader_view.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';

import 'novel_reader_fixture.dart';

/// The novel reader when the chapter's text never comes: a chapter that
/// fails to load, or one gone from the library.
void main() {
  final fixture = NovelReaderFixture()..register();

  // First: its reader writes (see NovelReaderFixture).
  testWidgets(
    'leaving a chapter that never loaded keeps its place and read mark',
    (tester) async {
      // Read once, and opened again at six tenths, offline.
      fixture.seed(read: true, lastPageRead: '0.6');
      await fixture.open(tester, () => throw Exception('offline'));
      expect(find.byType(ErrorState), findsOneWidget);

      await fixture.goBack(tester);
      await fixture.settleWrites(tester);

      expect(find.byType(NovelReaderView), findsNothing);
      expect(fixture.chapter.lastPageRead, '0.6');
      expect(fixture.chapter.isRead, isTrue);
    },
  );

  testWidgets('a chapter that is gone says so, rather than throwing', (
    tester,
  ) async {
    await fixture.open(
      tester,
      () => ('<p>Text</p>', null),
      id: fixture.chapterId + 1000,
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorState), findsOneWidget);

    await fixture.goBack(tester);
    expect(find.byType(NovelReaderView), findsNothing);
  });
}
