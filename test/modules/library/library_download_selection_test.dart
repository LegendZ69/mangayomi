import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/library_screen.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/widgets/bottom_select_bar.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

Manga _manga(String name, {bool local = false}) => Manga(
  source: 'Demo',
  author: '',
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
  isLocalArchive: local,
);

void main() {
  final en = AppLocalizationsEn();
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    // The test binding answers every request with a 400; step out of it for
    // the one download Isar needs.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mangayomi-download-sel-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  // Unmounting leaves cache timers behind, and Isar results still on their
  // way into the fake-async zone would keep the database from closing.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 6));
    await settle(tester);
  }

  /// Writes [series] with [chapters] chapters each, [read] of them read.
  Future<void> seed(
    WidgetTester tester,
    Manga series, {
    required int chapters,
    int read = 0,
  }) => tester.runAsync(
    () => db.writeTxn(() async {
      await db.mangas.put(series);
      for (var i = 0; i < chapters; i++) {
        final chapter = Chapter(
          mangaId: series.id,
          name: 'Chapter ${i + 1}',
          url: '${series.link}/${i + 1}',
          isRead: i < read,
        );
        await db.chapters.put(chapter);
        chapter.manga.value = series;
        await chapter.manga.save();
      }
    }),
  );

  /// The library with every one of [selected] selected, selection bar up.
  Future<ProviderContainer> pumpSelected(
    WidgetTester tester,
    List<Manga> selected,
  ) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(retry: (_, _) => null);
    addTearDown(container.dispose);
    addTearDown(() => unmount(tester));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) =>
                    const LibraryScreen(itemType: ItemType.manga, search: null),
              ),
            ],
          ),
          builder: BotToastInit(),
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await settle(tester);
    for (final series in selected) {
      container.read(mangasListStateProvider.notifier).selectAll(series);
    }
    container.read(isLongPressedStateProvider.notifier).update(true);
    await settle(tester);
    return container;
  }

  Finder downloadButton() => find.descendant(
    of: find.byType(BottomSelectBar),
    matching: find.byTooltip(en.download),
  );

  int queued() => db.downloads.countSync();

  testWidgets('a large batch asks first, and Cancel queues nothing', (
    tester,
  ) async {
    final long = _manga('Long');
    final short = _manga('Short');
    await seed(tester, long, chapters: 45, read: 5);
    await seed(tester, short, chapters: 30);
    final container = await pumpSelected(tester, [long, short]);

    await tester.tap(downloadButton());
    await settle(tester);

    // 40 + 30 unread, past the 50 that start without asking.
    expect(find.text(en.queue_chapters_confirm_title(70)), findsOneWidget);
    expect(find.text(en.queue_chapters_confirm_message(2)), findsOneWidget);
    await tester.tap(find.text(en.cancel));
    await settle(tester);

    expect(queued(), 0);
    expect(container.read(isLongPressedStateProvider), isTrue);
    expect(container.read(mangasListStateProvider), hasLength(2));
  });

  testWidgets('nothing to download says so and keeps the selection', (
    tester,
  ) async {
    final finished = _manga('Finished');
    final local = _manga('Scanned', local: true);
    await seed(tester, finished, chapters: 3, read: 3);
    // Unread, but a local series has nothing to download.
    await seed(tester, local, chapters: 4);
    final container = await pumpSelected(tester, [finished, local]);

    await tester.tap(downloadButton());
    await settle(tester);

    expect(find.text(en.nothing_to_download), findsOneWidget);
    expect(find.byType(ShioriDialog), findsNothing);
    expect(queued(), 0);
    expect(container.read(isLongPressedStateProvider), isTrue);
    // The toast's own timer.
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
  });
}
