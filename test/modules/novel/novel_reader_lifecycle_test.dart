import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/novel_reader_view.dart';
import 'package:material_ui/material_ui.dart';

import 'novel_reader_fixture.dart';

/// The novel reader sent to the background, where the system may end the
/// app without the reader ever being closed. A file of its own, as its
/// reader writes (see [NovelReaderFixture]).
void main() {
  final fixture = NovelReaderFixture()..register();

  testWidgets('sent away, the reader writes its place without closing', (
    tester,
  ) async {
    fixture.seed(read: false, lastPageRead: '0');
    final text = [
      for (var i = 0; i < 200; i++) '<p>Paragraph $i of the chapter.</p>',
    ].join();
    await fixture.open(tester, () => ('<div>$text</div>', null));
    // The saved place restored: the reader now stands somewhere.
    await tester.pump(const Duration(seconds: 2));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
    await tester.pump(const Duration(seconds: 2));

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await fixture.settleWrites(tester);

    expect(find.byType(NovelReaderView), findsOneWidget);
    expect(double.parse(fixture.chapter.lastPageRead!), greaterThan(0.1));
    expect(fixture.chapter.isRead, isFalse);

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    // Closed by unmounting: the reader's last writes then get through
    // before isar closes, which they do not after a pop of its route.
    await tester.pumpWidget(const SizedBox());
    await fixture.settleWrites(tester);
  });
}
