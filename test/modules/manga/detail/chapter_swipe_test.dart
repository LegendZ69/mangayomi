import 'dart:async';
import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_swipe.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mangayomi-chapter-swipe-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  testWidgets('a swipe marks the row read before the save lands', (
    tester,
  ) async {
    final chapter = Chapter(id: 1, mangaId: 1, name: 'Chapter 1');
    // Holds the save back, as a busy write queue does.
    final busy = Completer<void>();
    unawaited(dbWriteQueue.run(() => busy.future));

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          home: Scaffold(
            body: ChapterSwipe(
              chapter: chapter,
              builder: (_) => SizedBox(
                width: 400,
                height: 60,
                child: Text(chapter.isRead! ? 'read' : 'unread'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('unread'), findsOneWidget);

    // Leftwards: the end action, which is "mark read" by default.
    await tester.drag(find.text('unread'), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(find.text('read'), findsOneWidget);
    expect(db.chapters.getSync(1), isNull);

    busy.complete();
    await tester.runAsync(() => dbWriteQueue.run(() {}));
    expect(db.chapters.getSync(1)?.isRead, isTrue);
  });

  Future<void> pumpSwipe(
    WidgetTester tester,
    Chapter chapter, {
    TextDirection textDirection = TextDirection.ltr,
    bool canDownload = true,
    List<Override> overrides = const [],
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: buildShioriTheme(
          brightness: Brightness.dark,
          colors: FlexColor.schemesList[2].dark,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        home: Directionality(
          textDirection: textDirection,
          child: Scaffold(
            body: ChapterSwipe(
              chapter: chapter,
              canDownload: canDownload,
              builder: (_) => const SizedBox(
                key: ValueKey('row'),
                width: 400,
                height: 60,
                child: Text('row'),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  // In Arabic or Persian a start-to-end swipe goes leftwards and uncovers the
  // right-hand side; the icon sat on the left, still under the row.
  testWidgets('right to left, the icon is in the uncovered strip', (
    tester,
  ) async {
    await pumpSwipe(
      tester,
      Chapter(id: 1, mangaId: 1, name: 'Chapter 1'),
      textDirection: TextDirection.rtl,
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('row'))),
    );
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
    }

    final swipe = tester.getRect(find.byType(Dismissible));
    final row = tester.getRect(find.byKey(const ValueKey('row')));
    final icon = tester.getCenter(find.byType(Icon));
    expect(row.right, lessThan(swipe.right));
    expect(icon.dx, inInclusiveRange(row.right, swipe.right));

    await gesture.up();
    await tester.pumpAndSettle();
  });

  // A local series' rows, or those of a source that is not installed, have
  // no download button; a download swipe there queued a download that could
  // only fail.
  testWidgets('a row that cannot be downloaded has no download swipe', (
    tester,
  ) async {
    final chapter = Chapter(id: 1, mangaId: 1, name: 'Chapter 1');
    await tester.runAsync(() => db.writeTxn(() => db.chapters.put(chapter)));
    await pumpSwipe(
      tester,
      chapter,
      canDownload: false,
      overrides: [
        chapterSwipeEndActionStateProvider.overrideWithValue(
          ChapterSwipeAction.download,
        ),
      ],
    );
    // The other direction keeps its own action.
    expect(
      tester.widget<Dismissible>(find.byType(Dismissible)).direction,
      DismissDirection.startToEnd,
    );

    // Leftwards: the end action.
    await tester.drag(find.text('row'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.runAsync(() => dbWriteQueue.run(() {}));
    expect(db.downloads.countSync(), 0);
  });
}
