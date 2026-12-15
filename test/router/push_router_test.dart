import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/core/navigation/app_navigator.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/router/push_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

Manga _manga({String? lang = 'en', String? source = 'Demo'}) => Manga(
  source: source,
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: lang,
  link: '/series',
  name: 'Series',
  status: Status.ongoing,
  description: '',
  sourceId: 1,
  favorite: true,
);

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('push_router');
    db = await Isar.open(
      [MangaSchema, ChapterSchema, SourceSchema, DownloadSchema],
      directory: dir.path,
      name: 'push_router_${dir.path.hashCode}',
    );
    app.isar = db;
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// A chapter of [manga], saved with its link as the app reads it.
  Future<Chapter> chapterOf(Manga manga, {bool downloaded = false}) async {
    final chapter = Chapter(mangaId: null, name: 'Chapter 1');
    await db.writeTxn(() async {
      await db.mangas.put(manga);
      chapter.mangaId = manga.id;
      await db.chapters.put(chapter);
      chapter.manga.value = manga;
      await chapter.manga.save();
      if (downloaded) {
        await db.downloads.put(
          Download(
            id: chapter.id,
            succeeded: 3,
            failed: 0,
            total: 3,
            isDownload: true,
            isStartDownload: false,
          ),
        );
      }
    });
    return chapter;
  }

  late BuildContext tileContext;

  /// A home page whose tile can be taken out of the tree, as a list tile is
  /// when it scrolls away.
  Future<StateSetter> pump(WidgetTester tester) async {
    late StateSetter setHome;
    var showTile = true;
    final router = GoRouter(
      navigatorKey: navigatorKey,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHome = (fn) {
                  fn();
                  showTile = false;
                  setState(() {});
                };
                return showTile
                    ? Builder(
                        builder: (context) {
                          tileContext = context;
                          return const Text('tile');
                        },
                      )
                    : const Text('no tile');
              },
            ),
          ),
        ),
        GoRoute(
          path: '/mangaReaderView',
          builder: (_, state) => Scaffold(body: Text('reader ${state.extra}')),
        ),
        GoRoute(
          path: '/migrate',
          builder: (_, state) =>
              Scaffold(body: Text('migrate ${(state.extra as Manga).name}')),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        theme: buildShioriTheme(
          brightness: Brightness.light,
          colors: FlexColor.schemesList[2].light,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        builder: BotToastInit(),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    return setHome;
  }

  Future<void> dismissToasts(WidgetTester tester) async {
    BotToast.cleanAll();
    await tester.pumpAndSettle();
  }

  testWidgets('a downloaded chapter opens with its extension uninstalled', (
    tester,
  ) async {
    final chapter = await tester.runAsync(
      () => chapterOf(_manga(), downloaded: true),
    );
    await pump(tester);

    pushMangaReaderView(context: tileContext, chapter: chapter!);
    await tester.pumpAndSettle();

    expect(find.text('reader ${chapter.id}'), findsOne);
    expect(find.text('Source is not installed!'), findsNothing);
  });

  testWidgets('an installed, active source still opens the reader', (
    tester,
  ) async {
    final chapter = await tester.runAsync(() async {
      await db.writeTxn(
        () => db.sources.put(
          Source(name: 'Demo', lang: 'en', isAdded: true, isActive: true),
        ),
      );
      // A synced row, isLocalArchive null: the source alone lets it through.
      return chapterOf(_manga()..isLocalArchive = null);
    });
    await pump(tester);

    pushMangaReaderView(context: tileContext, chapter: chapter!);
    await tester.pumpAndSettle();

    expect(find.text('reader ${chapter.id}'), findsOne);
  });

  // Synced or restored rows: each of these used to throw a null check, so
  // the tap opened nothing and said nothing.
  for (final (label, manga) in [
    ('no lang', () => _manga(lang: null)),
    ('no source', () => _manga(source: null)),
    ('no isLocalArchive', () => _manga()..isLocalArchive = null),
  ]) {
    testWidgets('a series with $label says its source is not installed', (
      tester,
    ) async {
      final chapter = await tester.runAsync(() => chapterOf(manga()));
      await pump(tester);

      await pushMangaReaderView(context: tileContext, chapter: chapter!);
      // BotToast puts the toast in on the next frame.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('Source is not installed!'), findsOne);
      expect(find.textContaining('reader'), findsNothing);
      await dismissToasts(tester);
    });
  }

  testWidgets('Migrate opens once the tapped tile has left the tree', (
    tester,
  ) async {
    final chapter = await tester.runAsync(() => chapterOf(_manga()));
    final removeTile = await pump(tester);

    await pushMangaReaderView(context: tileContext, chapter: chapter!);
    await tester.pump();
    removeTile(() {});
    await tester.pump();
    expect(find.text('no tile'), findsOne);

    await tester.tap(find.text('Migrate'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('migrate Series'), findsOne);
    await dismissToasts(tester);
  });
}
