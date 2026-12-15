import 'dart:async';
import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/detail/manga_detail_main.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_list_tile_widget.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_quick_filters.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_genre_chip.dart';
import 'package:mangayomi/modules/widgets/bottom_select_bar.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:shiori/shiori.dart';

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-detail-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
    final manga = Manga(
      source: 'Demo',
      author: 'Author',
      artist: '',
      genre: const ['Drama'],
      imageUrl: null,
      lang: 'en',
      link: '/series',
      name: 'Series',
      status: Status.ongoing,
      description: 'A description.',
      sourceId: null,
      favorite: true,
    );
    await db.writeTxn(() async {
      await db.mangas.put(manga);
      for (var i = 3; i >= 1; i--) {
        final chapter = Chapter(
          mangaId: manga.id,
          name: 'Chapter $i',
          isRead: i == 1,
        );
        await db.chapters.put(chapter);
        chapter.manga.value = manga;
        await chapter.manga.save();
      }
    });
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  // [mangaId] null shows an empty page in its place, which closes the detail
  // page while [container] lives on.
  Widget app_(int? mangaId, ProviderContainer container) =>
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: mangaId == null
              ? const SizedBox.shrink()
              : MangaReaderDetail(mangaId: mangaId),
        ),
      );

  Future<ProviderContainer> openDetail(
    WidgetTester tester,
    int mangaId, {
    Size size = const Size(400, 900),
    ProviderContainer? container,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (container == null) {
      container = ProviderContainer();
      addTearDown(container.dispose);
    }
    await tester.pumpWidget(app_(mangaId, container));
    await settle(tester);
    return container;
  }

  Future<Manga> addSeries(
    WidgetTester tester,
    String name, {
    int chapters = 3,
    bool isLocalArchive = false,
    bool withHistory = false,
  }) async {
    final manga = Manga(
      source: isLocalArchive ? 'local' : 'Demo',
      author: 'Author',
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: 'en',
      link: '/$name',
      name: name,
      status: Status.ongoing,
      description: '',
      sourceId: null,
      favorite: true,
      isLocalArchive: isLocalArchive,
    );
    await tester.runAsync(
      () => db.writeTxn(() async {
        await db.mangas.put(manga);
        for (var i = chapters; i >= 1; i--) {
          final chapter = Chapter(
            mangaId: manga.id,
            name: 'Chapter $i',
            isRead: true,
          );
          await db.chapters.put(chapter);
          chapter.manga.value = manga;
          await chapter.manga.save();
          if (withHistory && i == 1) {
            final history = History(
              itemType: ItemType.manga,
              chapterId: chapter.id,
              mangaId: manga.id,
              date: '0',
            );
            await db.historys.put(history);
            history.chapter.value = chapter;
            await history.chapter.save();
          }
        }
      }),
    );
    return manga;
  }

  Future<void> select(WidgetTester tester, String chapterName) async {
    await tester.longPress(
      find.ancestor(
        of: find.text(chapterName),
        matching: find.byType(ChapterListTileWidget),
      ),
    );
    // Lets the selection bar slide in.
    await settle(tester);
  }

  Finder bottomBarButton(String tooltip) => find.descendant(
    of: find.byType(BottomSelectBar),
    matching: find.byTooltip(tooltip),
  );

  // Opened straight from a fresh database, with no sort or filter saved for
  // the series (they used to be created only by tapping its card), the page
  // used to fail on a null check.
  testWidgets('opens on a fresh database and offers the next chapter', (
    tester,
  ) async {
    final manga = await tester.runAsync(() => db.mangas.where().findFirst());
    await openDetail(tester, manga!.id!);
    expect(tester.takeException(), isNull);
    expect(find.text('Series'), findsWidgets);
    expect(find.textContaining('Chapter 2'), findsWidgets);
    expect(find.text('No estimate'), findsOneWidget);
  });

  // A Kotatsu restore, or a title added from a tracker, has no author until
  // its source fills it in: the header used to fail on a null check.
  testWidgets('a series with no author yet reads as unknown', (tester) async {
    final id = await tester.runAsync(
      () => db.writeTxn(
        () => db.mangas.put(
          Manga(
            source: 'Demo',
            author: null,
            artist: '',
            genre: const [],
            imageUrl: null,
            lang: 'en',
            link: '/restored',
            name: 'Restored',
            status: Status.ongoing,
            description: '',
            sourceId: null,
            favorite: true,
          ),
        ),
      ),
    );
    await openDetail(tester, id!);
    expect(tester.takeException(), isNull);
    expect(find.text('Unknown'), findsOneWidget);
  });

  // Nor genres, for a title added from a tracker: the header failed on them
  // too.
  testWidgets('a series with no genres yet opens', (tester) async {
    final id = await tester.runAsync(
      () => db.writeTxn(
        () => db.mangas.put(
          Manga(
            source: 'Demo',
            author: null,
            artist: null,
            genre: null,
            imageUrl: null,
            lang: 'en',
            link: '/tracked',
            name: 'Tracked',
            status: Status.unknown,
            description: null,
            sourceId: null,
            favorite: true,
          ),
        ),
      ),
    );
    await openDetail(tester, id!);
    expect(tester.takeException(), isNull);
    expect(find.text('Tracked'), findsWidgets);
    expect(find.byType(DetailGenreChip), findsNothing);
  });

  // The same rows can lack a name too, which the title read with a null check.
  testWidgets('a series with no name opens', (tester) async {
    final id = await tester.runAsync(
      () => db.writeTxn(
        () => db.mangas.put(
          Manga(
            source: 'Demo',
            author: 'Author',
            artist: '',
            genre: const ['Drama'],
            imageUrl: null,
            lang: 'en',
            link: '/no-name',
            name: null,
            status: Status.ongoing,
            description: '',
            sourceId: null,
            favorite: true,
          ),
        ),
      ),
    );
    await openDetail(tester, id!);
    expect(tester.takeException(), isNull);
    expect(find.byType(DetailGenreChip), findsOneWidget);
  });

  // A local series being read shows both "Current chapter" and "Add
  // chapters" beside the count, which on a 360 dp phone was wider than the
  // row and ran off the screen.
  testWidgets('a local series fits its chapter row on a narrow phone', (
    tester,
  ) async {
    final id = await tester.runAsync(
      () => db.writeTxn(() async {
        final manga = Manga(
          source: 'local',
          author: '',
          artist: '',
          genre: const [],
          imageUrl: '',
          lang: '',
          link: '/local',
          name: 'Local',
          status: Status.unknown,
          description: '',
          sourceId: null,
          favorite: true,
          isLocalArchive: true,
        );
        await db.mangas.put(manga);
        for (var i = 1; i <= 120; i++) {
          final chapter = Chapter(mangaId: manga.id, name: 'Chapter $i');
          await db.chapters.put(chapter);
          chapter.manga.value = manga;
          await chapter.manga.save();
          // Opened once, so the page offers to jump back to it.
          if (i == 1) {
            final history = History(
              itemType: ItemType.manga,
              chapterId: chapter.id,
              mangaId: manga.id,
              date: '0',
            );
            await db.historys.put(history);
            history.chapter.value = chapter;
            await history.chapter.save();
          }
        }
        return manga.id;
      }),
    );
    await openDetail(tester, id!, size: const Size(360, 900));
    expect(tester.takeException(), isNull);
    expect(find.text('Current chapter'), findsOneWidget);
    expect(find.text('Add chapters'), findsOneWidget);
  });

  // The list is built from the series' chapter link, loaded once per Manga
  // object: deleting a local chapter, which writes no series row, left it
  // listed until the page was reopened.
  testWidgets('a chapter deleted while the page is open leaves the list', (
    tester,
  ) async {
    final manga = await addSeries(tester, 'Deleted');
    await openDetail(tester, manga.id!);
    expect(find.text('Chapter 3'), findsOneWidget);
    final chapter = await tester.runAsync(
      () => db.chapters
          .filter()
          .mangaIdEqualTo(manga.id)
          .nameEqualTo('Chapter 3')
          .findFirst(),
    );
    await tester.runAsync(() => chapterRepository.deleteAll([chapter!.id!]));
    await settle(tester);
    expect(find.text('Chapter 3'), findsNothing);
    expect(find.text('Chapter 2'), findsOneWidget);
    expect(find.text('2 chapters'), findsOneWidget);
  });

  // In the wide layout the empty list's filler sat above the quick filters,
  // pushing the chip that emptied the list a window height down.
  testWidgets('wide layout keeps the quick filters on screen when empty', (
    tester,
  ) async {
    final manga = await addSeries(tester, 'Empty', chapters: 0);
    await openDetail(tester, manga.id!, size: const Size(1000, 700));
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.byType(ChapterQuickFilters)).dy,
      lessThan(700),
    );
  });

  // Count, "Current chapter" and "Add chapters" did not fit the half-window
  // pane of an 800 px window.
  testWidgets('wide layout header fits a local series with history', (
    tester,
  ) async {
    final manga = await addSeries(
      tester,
      'Local',
      isLocalArchive: true,
      withHistory: true,
    );
    await openDetail(tester, manga.id!, size: const Size(800, 600));
    expect(tester.takeException(), isNull);
    expect(find.text('Add chapters'), findsOneWidget);
  });

  testWidgets('the selection bar is labelled by what it does to the whole '
      'selection', (tester) async {
    final manga = await addSeries(tester, 'Labels');
    await openDetail(tester, manga.id!);
    await select(tester, 'Chapter 3');
    await select(tester, 'Chapter 2');
    // Every selected chapter is read: the button marks them unread.
    expect(bottomBarButton('Mark as unread'), findsOneWidget);
    expect(bottomBarButton('Mark as read'), findsNothing);
  });

  // With the last row selected it read past the end of the list.
  testWidgets('"Mark below as read" on the last row does nothing', (
    tester,
  ) async {
    final manga = await addSeries(tester, 'Below');
    await openDetail(tester, manga.id!);
    await select(tester, 'Chapter 1');
    await tester.tap(bottomBarButton('Mark below as read'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(bottomBarButton('Mark below as read'), findsNothing);
  });

  // The handler read its ref after queuing the downloads, by when the page
  // could be gone.
  testWidgets('Download outlives the page', (tester) async {
    final manga = await addSeries(tester, 'Download');
    final container = await openDetail(tester, manga.id!);
    await select(tester, 'Chapter 3');
    final gate = Completer<void>();
    unawaited(dbWriteQueue.run(() => gate.future));
    await tester.tap(bottomBarButton('Download'));
    await tester.pump();
    await tester.pumpWidget(app_(null, container));
    gate.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  // The scroll offset's provider was made per page and never disposed: the
  // container kept one more element after each visit.
  testWidgets('a visit leaves no provider behind', (tester) async {
    final manga = await addSeries(tester, 'Visits');
    final live = _LiveProviders();
    final container = ProviderContainer(observers: [live]);
    addTearDown(container.dispose);
    Future<int> visit() async {
      await openDetail(tester, manga.id!, container: container);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
      await tester.pump();
      await tester.pumpWidget(app_(null, container));
      await settle(tester);
      return live.count;
    }

    final first = await visit();
    expect(await visit(), first);
  });

  // The chapter query fires for every chapter written, any series's: a
  // library update ended the selection on the open page.
  testWidgets('a write to another series keeps the selection', (tester) async {
    final manga = await addSeries(tester, 'Mine');
    final other = await addSeries(tester, 'Other');
    await openDetail(tester, manga.id!);
    await select(tester, 'Chapter 3');
    expect(bottomBarButton('Mark below as read'), findsOneWidget);
    final chapter = await tester.runAsync(
      () => db.chapters.filter().mangaIdEqualTo(other.id).findFirst(),
    );
    // Straight to Isar: the write queue's tail may be left in an earlier
    // test's fake zone, where nothing pumps it any more.
    await tester.runAsync(
      () => db.writeTxn(() => db.chapters.put(chapter!..isBookmarked = true)),
    );
    await settle(tester);
    expect(bottomBarButton('Mark below as read'), findsOneWidget);
  });
}

/// Counts the providers alive in a container.
final class _LiveProviders extends ProviderObserver {
  int count = 0;

  @override
  void didAddProvider(ProviderObserverContext context, Object? value) =>
      count++;

  @override
  void didDisposeProvider(ProviderObserverContext context) => count--;
}
