import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/manga/reader/mixins/reader_continuous_restore.dart';
import 'package:mangayomi/modules/manga/reader/reader_view.dart';
import 'package:mangayomi/modules/manga/reader/u_chap_data_preload.dart';
import 'package:mangayomi/modules/manga/reader/widgets/reader_bottom_bar.dart';
import 'package:mangayomi/modules/reader_common/reader_chapter_navigation.dart';
import 'package:mangayomi/services/get_chapter_pages.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/screen_brightness.dart';
import 'package:mangayomi/services/volume_keys.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

const _wakelockChannel =
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
const _volumeKeysChannel = MethodChannel('com.kodjodevf.mangayomi.volume_keys');
const _brightnessChannel = MethodChannel(
  'com.kodjodevf.mangayomi.screen_brightness',
);

/// Reads the wakelock plugin's message, its toggle written as a type of
/// its own (129) around a list.
class _WakelockCodec extends StandardMessageCodec {
  const _WakelockCodec();

  @override
  Object? readValueOfType(int type, ReadBuffer buffer) =>
      type == 129 ? readValue(buffer) : super.readValueOfType(type, buffer);
}

/// The reader itself, on chapters whose pages never load (the test has no
/// network): where it opens, what it saves and what it leaves behind.
void main() {
  late Directory directory;
  late Manga manga;
  late List<Chapter> chapters;

  /// What the screen was last told: the wakelock, the volume keys, the
  /// brightness.
  bool? wakelock;
  String? volumeKeys;
  String? brightness;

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
    directory = Directory.systemTemp.createTempSync('manga_reader_view');
    isar = await Isar.open(
      [
        MangaSchema,
        ChangedPartSchema,
        ChapterSchema,
        UpdateSchema,
        HistorySchema,
        DownloadSchema,
        SourceSchema,
        SettingsSchema,
        TrackSchema,
      ],
      directory: directory.path,
      name: 'manga_reader_view_${directory.path.hashCode}',
    );
    manga = Manga(
      source: 'test',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: '',
      lang: 'en',
      link: '/test',
      name: 'Series',
      status: Status.ongoing,
      description: '',
      sourceId: 1,
    );
    chapters = [
      for (var i = 1; i <= 2; i++)
        Chapter(mangaId: null, name: 'Chapter $i', url: '/$i', isRead: false),
    ];
    isar.writeTxnSync(() {
      isar.settings.putSync(Settings());
      isar.mangas.putSync(manga);
      for (final chapter in chapters) {
        chapter
          ..mangaId = manga.id
          ..manga.value = manga;
        isar.chapters.putSync(chapter);
        chapter.manga.saveSync();
      }
    });

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    wakelock = null;
    volumeKeys = null;
    brightness = null;
    messenger.setMockMessageHandler(_wakelockChannel, (message) async {
      final args = const _WakelockCodec().decodeMessage(message) as List;
      wakelock = (args.single as List).single as bool;
      return const StandardMessageCodec().encodeMessage(<Object?>[null]);
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => call.method == 'isFullScreen' ? false : null,
    );
    VolumeKeys.debugSupported = true;
    messenger.setMockMethodCallHandler(_volumeKeysChannel, (call) async {
      volumeKeys = call.method;
      return null;
    });
    ScreenBrightness.debugSupported = true;
    messenger.setMockMethodCallHandler(_brightnessChannel, (call) async {
      brightness = call.method;
      return null;
    });
    ReaderChapterNavigation.reset();
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(_wakelockChannel, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      null,
    );
    messenger.setMockMethodCallHandler(_volumeKeysChannel, null);
    messenger.setMockMethodCallHandler(_brightnessChannel, null);
    VolumeKeys.debugSupported = null;
    ScreenBrightness.debugSupported = null;
    ReaderChapterNavigation.reset();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// [chapter] as [count] pages, none of which will load.
  GetChapterPagesModel pagesOf(Chapter chapter, int count) {
    final model = GetChapterPagesModel(
      path: null,
      pageUrls: [
        for (var i = 0; i < count; i++)
          PageUrl('https://example.test/${chapter.id}/$i'),
      ],
      isLocaleList: List.filled(count, false),
      archiveImages: List.filled(count, null),
      localImagePaths: List.filled(count, null),
      uChapDataPreload: [],
    );
    model.uChapDataPreload.addAll([
      for (var i = 0; i < count; i++)
        UChapDataPreload(
          chapter,
          null,
          model.pageUrls[i],
          false,
          null,
          i,
          model,
          i,
        ),
    ]);
    return model;
  }

  /// The settings: [mode] for every series, [pageMode] for this one, and
  /// the first chapter left at [savedPage]; the screen as [brightness]
  /// says, the volume keys turning pages if [volumeKeysPaging].
  void configure({
    required ReaderMode mode,
    PageMode pageMode = PageMode.onePage,
    int savedPage = 0,
    int brightness = -1,
    bool volumeKeysPaging = false,
  }) {
    isar.writeTxnSync(
      () => isar.settings.putSync(
        isar.settings.getSync(227)!
          ..defaultReaderMode = mode
          ..readerScreenBrightness = brightness
          ..volumeKeysPaging = volumeKeysPaging
          ..personalPageModeList = [
            PersonalPageMode(mangaId: manga.id, pageMode: pageMode),
          ]
          ..chapterPageIndexList = [
            if (savedPage > 0)
              ChapterPageIndex(chapterId: chapters.first.id, index: savedPage),
          ],
      ),
    );
  }

  /// The page the first chapter is saved at, as the next opening reads it.
  int? savedPage() => isar.settings
      .getSync(227)!
      .chapterPageIndexList
      ?.where((e) => e.chapterId == chapters.first.id)
      .firstOrNull
      ?.index;

  Widget gallery(Chapter chapter, {int pages = 30}) => MangaChapterPageGallery(
    chapter: chapter,
    chapterUrlModel: pagesOf(chapter, pages),
  );

  Future<void> open(WidgetTester tester, Widget home) async {
    // A landscape window, as on a desktop.
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (retryCount, error) => null,
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  /// Lets every write queued so far through. Isar answers on the real event
  /// loop and the transaction then goes on in the fake one, so both are
  /// turned until the queue reaches a marker. Not drained, a transaction
  /// would stay open for good once the test stops pumping, and the
  /// tearDown's isar.close, which waits for it, would hang: under a loaded
  /// machine half a second was not always enough.
  Future<void> drainWrites(WidgetTester tester) async {
    var drained = false;
    unawaited(dbWriteQueue.run(() => drained = true));
    for (var i = 0; i < 1000 && !drained; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(drained, isTrue, reason: 'the reader writes never got through');
  }

  /// Closes the reader, and lets the history it writes as it goes finish
  /// (on the real clock, as the database does), before the next test
  /// closes the database.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await drainWrites(tester);
    // And the reader's own delays: the mode's name, the tap zones.
    await tester.pump(const Duration(seconds: 5));
    await drainWrites(tester);
    await tester.runAsync(() async {
      unawaited(dbWriteQueue.run(() {}));
    });
  }

  testWidgets('a double page chapter opens and closes at its saved page', (
    tester,
  ) async {
    configure(
      mode: ReaderMode.ltr,
      pageMode: PageMode.doublePage,
      savedPage: 20,
    );
    await open(tester, gallery(chapters.first));

    final pageView = tester.widget<PageView>(find.byType(PageView));
    final spread = pageView.controller!.page;

    await close(tester);
    // Pages 21 and 22 make the eleventh spread.
    expect(spread, 10);
    expect(savedPage(), 20);
  });

  testWidgets('switching to horizontal continuous keeps the page', (
    tester,
  ) async {
    configure(
      mode: ReaderMode.ltr,
      pageMode: PageMode.doublePage,
      savedPage: 20,
    );
    await open(tester, gallery(chapters.first));
    final bar = tester.widget<ReaderBottomBar>(find.byType(ReaderBottomBar));
    bar.onReaderModeChanged(
      ReaderMode.horizontalContinuous,
      tester.element(find.byType(MangaChapterPageGallery)) as WidgetRef,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));

    await close(tester);
    expect(savedPage(), 20);
  });

  testWidgets('a mouse wheel reads on from a webtoon chapter saved page', (
    tester,
  ) async {
    configure(mode: ReaderMode.webtoon, savedPage: 5);
    await open(tester, gallery(chapters.first));

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(const Offset(600, 400)));
    for (var i = 0; i < 10; i++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 400)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));

    await close(tester);
    expect(savedPage(), greaterThan(5));
  });

  testWidgets('a key reads on from a webtoon chapter saved page', (
    tester,
  ) async {
    configure(mode: ReaderMode.webtoon, savedPage: 5);
    await open(tester, gallery(chapters.first));

    // A key scrolls three quarters of a screen.
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await close(tester);
    expect(savedPage(), greaterThan(5));
  });

  group('going without closing', () {
    Future<void> turnPage(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('a desktop quit writes the page read up to', (tester) async {
      configure(mode: ReaderMode.ltr, savedPage: 5);
      await open(tester, gallery(chapters.first));
      await turnPage(tester);
      final beforeQuit = savedPage();

      // The process ends after this: dispose never runs.
      final response = tester.binding.handleRequestAppExit();
      await drainWrites(tester);
      final afterQuit = savedPage();

      await close(tester);
      expect(beforeQuit, 5);
      expect(afterQuit, 6);
      expect(await response, AppExitResponse.exit);
    });

    testWidgets('a hidden window, which desktop systems never pause, gives '
        'the screen back and keeps the page', (tester) async {
      configure(mode: ReaderMode.ltr, savedPage: 5, volumeKeysPaging: true);
      await open(tester, gallery(chapters.first));
      await turnPage(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await drainWrites(tester);
      final away = (wakelock, volumeKeys, savedPage());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      final back = (wakelock, volumeKeys);

      await close(tester);
      expect(away, (false, 'disable', 6));
      expect(back, (true, 'enable'));
    });
  });

  group('splitting pages', () {
    ReaderContinuousRestore reader(WidgetTester tester) =>
        tester.state(find.byType(MangaChapterPageGallery));

    testWidgets('a page that loads before the list is built again is the '
        'one split', (tester) async {
      configure(mode: ReaderMode.webtoon);
      await open(tester, gallery(chapters.first));
      final state = reader(tester);

      // Page 3 loads as a strip of four slices, then page 9, built at 8
      // before those slices moved it, as one of three.
      state.splitTallPage(2, 100, 800);
      state.splitTallPage(8, 120, 600);
      final indexes = [for (final p in state.pages) p.index];
      final slices = [
        for (final p in state.pages)
          if (p.srcRect != null) (p.index, p.srcRect!.width),
      ];

      await close(tester);
      expect(indexes.take(15), [0, 1, 2, 2, 2, 2, 3, 4, 5, 6, 7, 8, 8, 8, 9]);
      expect(slices, [
        for (var i = 0; i < 4; i++) (2, 100.0),
        for (var i = 0; i < 3; i++) (8, 120.0),
      ]);
    });

    testWidgets('a split before the saved page keeps restoring that page', (
      tester,
    ) async {
      configure(mode: ReaderMode.webtoon, savedPage: 10);
      await open(tester, gallery(chapters.first));
      final state = reader(tester);
      final before = state.initialContinuousTargetIndex;

      state.splitTallPage(8, 100, 600);
      final after = state.initialContinuousTargetIndex;
      final target = state.pages[after!].index;

      await close(tester);
      expect(before, 10);
      expect(after, 12);
      expect(target, 10);
    });
  });

  group('switching chapters', () {
    /// Opens the first chapter with the screen kept on, the volume keys
    /// turning pages and a brightness of its own, then replaces it, as a
    /// chapter switch does, with [next].
    Future<void> switchTo(WidgetTester tester, Widget next) async {
      configure(mode: ReaderMode.ltr, brightness: 50, volumeKeysPaging: true);
      await open(tester, gallery(chapters.first));
      expect((wakelock, volumeKeys, brightness), (true, 'enable', 'set'));

      ReaderChapterNavigation.markNavigatingToChapter();
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .pushReplacement(MaterialPageRoute<void>(builder: (_) => next)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('the next chapter keeps the screen as it set it', (
      tester,
    ) async {
      await switchTo(tester, gallery(chapters.last));
      final held = (wakelock, volumeKeys, brightness);
      final readers = find.byType(MangaChapterPageGallery).evaluate().length;

      await close(tester);
      expect(readers, 1);
      expect(held, (true, 'enable', 'set'));
    });

    testWidgets('a next chapter not open yet gets the screen back', (
      tester,
    ) async {
      await switchTo(tester, const Scaffold(body: Text('loading')));
      final held = (wakelock, volumeKeys, brightness);

      await close(tester);
      expect(held, (false, 'disable', 'reset'));
    });

    testWidgets('a reader left under another gives back what it took again', (
      tester,
    ) async {
      configure(mode: ReaderMode.ltr, brightness: 50, volumeKeysPaging: true);
      await open(tester, gallery(chapters.first));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => gallery(chapters.last)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // Away and back: the first reader takes the screen again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      final retaken = (wakelock, volumeKeys, brightness);

      await close(tester);
      expect(retaken, (true, 'enable', 'set'));
      expect((wakelock, volumeKeys, brightness), (false, 'disable', 'reset'));
    });
  });

  testWidgets('a mouse wheel turns the page in vertical paged mode', (
    tester,
  ) async {
    configure(mode: ReaderMode.vertical);
    await open(tester, gallery(chapters.first));

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(const Offset(600, 400)));
    // Two notches of one flick: the second, within the first's turn, only
    // lets it go on.
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 100)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 100)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final page = tester
        .widget<PageView>(find.byType(PageView))
        .controller!
        .page;

    await close(tester);
    expect(page, 1);
  }, skip: !isDesktop);
}
