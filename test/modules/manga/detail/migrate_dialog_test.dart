import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/manga/detail/widgets/migrate_screen.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/get_detail.dart';
import 'package:shiori/shiori.dart';

/// #1137: tapping a result waited for the title's chapters before opening the
/// dialog, so a slow source looked like a tap that did nothing and a failing
/// one never opened it.
void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-migrate-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  // Lets the card's library lookup in Isar finish on real time: left pending,
  // it kept the database from closing.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  testWidgets('opens at once, then shows the error and retries', (
    tester,
  ) async {
    final source = Source(id: 1, name: 'Demo', lang: 'en');
    final replies = <Completer<MManga>>[];

    await tester.pumpWidget(
      ProviderScope(
        // As in the app, which doesn't retry a failed provider by itself.
        retry: (_, _) => null,
        overrides: [
          getDetailProvider(url: '/title', source: source).overrideWith((ref) {
            final reply = Completer<MManga>();
            replies.add(reply);
            return reply.future;
          }),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: MigrationMangaGlobalImageCard(
              oldManga: Manga(
                source: 'Old',
                author: '',
                artist: '',
                genre: const [],
                imageUrl: null,
                lang: 'en',
                link: '/old',
                name: 'Title',
                status: Status.ongoing,
                description: '',
                sourceId: null,
              ),
              manga: MManga(name: 'Title', link: '/title'),
              source: source,
            ),
          ),
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('Title'));
    await tester.pump();
    await tester.pump();

    // Open while the chapters load, and nothing to confirm yet.
    expect(find.byType(ShioriDialog), findsOneWidget);
    expect(find.byType(ShioriLoading), findsOneWidget);
    expect(replies, hasLength(1));

    replies.single.completeError(Exception('source is down'));
    await tester.pump();
    await tester.pump();

    expect(find.byType(ErrorState), findsOneWidget);
    expect(find.textContaining('source is down'), findsOneWidget);

    final l10n = AppLocalizations.of(
      tester.element(find.byType(ShioriDialog)),
    )!;
    await tester.tap(find.text(l10n.retry));
    await tester.pump();
    await tester.pump();
    expect(replies, hasLength(2));

    replies.last.complete(
      MManga(
        name: 'Title',
        chapters: [MChapter(name: 'Chapter 1')],
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(ErrorState), findsNothing);
    expect(find.text('Chapter 1'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Closes the dialog so its pending timers end with the test.
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  /// A library series with [read] of its three chapters read, opened on the
  /// migration dialog of a result whose detail is [preview], under a page of
  /// its own so the dialog's pops have somewhere to land.
  Future<(Manga, _PopCounter)> openMigrateDialog(
    WidgetTester tester, {
    required MManga preview,
    required int read,
  }) async {
    final source = Source(id: 2, name: 'New', lang: 'en');
    final oldManga = (await tester.runAsync(() async {
      final manga = Manga(
        source: 'Old',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: null,
        lang: 'en',
        link: '/old-${preview.hashCode}',
        name: 'Series',
        status: Status.ongoing,
        description: '',
        sourceId: null,
        favorite: true,
      );
      await db.writeTxn(() async {
        await db.mangas.put(manga);
        for (var i = 1; i <= 3; i++) {
          final chapter = Chapter(
            mangaId: manga.id,
            name: 'Chapter $i',
            isRead: i <= read,
          );
          await db.chapters.put(chapter);
          chapter.manga.value = manga;
          await chapter.manga.save();
        }
      });
      return db.mangas.get(manga.id!);
    }))!;
    final pops = _PopCounter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          getDetailProvider(
            url: '/new',
            source: source,
          ).overrideWith((ref) async => preview),
        ],
        child: MaterialApp(
          navigatorObservers: [pops],
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    body: MigrationMangaGlobalImageCard(
                      oldManga: oldManga,
                      manga: MManga(name: 'Series', link: '/new'),
                      source: source,
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await settle(tester);
    await tester.tap(find.text('Series'));
    await tester.pump();
    await tester.pump();
    pops.count = 0;
    return (oldManga, pops);
  }

  // The old chapters, with what was read and bookmarked, are deleted first and
  // only matching new ones get it back: migrating to a result with no
  // chapters lost all of it.
  testWidgets('a result with no chapters cannot be migrated to', (
    tester,
  ) async {
    final (oldManga, _) = await openMigrateDialog(
      tester,
      preview: MManga(name: 'Series', chapters: []),
      read: 2,
    );
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ShioriDialog)),
    )!;
    expect(find.text(l10n.migrate_no_chapters), findsOneWidget);
    final migrate = tester.widget<ShioriButton>(
      find.widgetWithText(ShioriButton, l10n.migrate),
    );
    expect(migrate.onPressed, isNull);

    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    final left = await tester.runAsync(
      () => db.chapters.filter().mangaIdEqualTo(oldManga.id).findAll(),
    );
    expect(left!.where((c) => c.isRead ?? false), hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  // A second press used to land between the migration's transactions and run
  // it all again: every chapter twice, and two more routes popped.
  testWidgets('a second press does not migrate a second time', (tester) async {
    final (oldManga, pops) = await openMigrateDialog(
      tester,
      preview: MManga(
        name: 'Series',
        chapters: [
          MChapter(name: 'Chapter 1', url: '/1'),
          MChapter(name: 'Chapter 2', url: '/2'),
        ],
      ),
      read: 1,
    );
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ShioriDialog)),
    )!;
    final migrate = find.widgetWithText(ShioriButton, l10n.migrate);
    await tester.tap(migrate);
    await tester.tap(migrate, warnIfMissed: false);
    for (var i = 0; i < 10; i++) {
      await settle(tester);
    }
    await tester.pumpAndSettle();

    final chapters = await tester.runAsync(
      () => db.chapters.filter().mangaIdEqualTo(oldManga.id).findAll(),
    );
    expect(
      chapters!.map((c) => c.name),
      unorderedEquals(['Chapter 1', 'Chapter 2']),
    );
    expect(chapters.singleWhere((c) => c.name == 'Chapter 1').isRead, isTrue);
    // The dialog and the page under it, and nothing else.
    expect(pops.count, 2);
    expect(find.text('open'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}

class _PopCounter extends NavigatorObserver {
  int count = 0;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => count++;
}
