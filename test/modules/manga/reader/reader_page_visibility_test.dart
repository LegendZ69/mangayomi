import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/subsampling_scale_image_view.dart'
    as ssiv;
import 'package:mangayomi/modules/manga/reader/u_chap_data_preload.dart';
import 'package:mangayomi/modules/manga/reader/widgets/reader_page_content.dart';
import 'package:mangayomi/modules/reader_common/providers/chapter_display.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

class _ByTitle extends ChapterNumberDisplay {
  @override
  Set<int> build() => {};
}

/// The single-page reader tells each page whether it is the one on show:
/// a landscape page zooms to the screen's height only then.
void main() {
  late Directory directory;

  setUpAll(() async {
    // The binding answers every request with a 400: step out of it for the
    // one download of the Isar core.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('reader_page_visibility');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'reader_page_visibility_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()..id = 227));
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('a page reached by a swipe is the visible one', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final chapter = Chapter(mangaId: 1, name: 'Chapter 1');
    // Transition pages stand in for images, which need the native decoder.
    final pages = [
      for (var i = 0; i < 3; i++)
        UChapDataPreload.transition(
          currentChapter: chapter,
          nextChapter: chapter,
          mangaName: 'Frieren',
          pageIndex: i,
        ),
    ];
    final current = ValueNotifier<int?>(0);
    final pageController = PageController();
    final listController = ListController();
    final scrollController = ScrollController();
    addTearDown(() {
      current.dispose();
      pageController.dispose();
      listController.dispose();
      scrollController.dispose();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [chapterNumberDisplayProvider.overrideWith(_ByTitle.new)],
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
          home: ReaderPageContent(
            pages: pages,
            chapter: chapter,
            readerMode: ReaderMode.ltr,
            pageMode: PageMode.onePage,
            backgroundColor: BackgroundColor.black,
            pagePreloadAmount: 1,
            initialScrollIndex: 0,
            currentPageViewIndex: current,
            pageViewPageCount: pages.length,
            isReverseHorizontal: false,
            isCurrentPageZoomed: false,
            listController: listController,
            continuousScrollController: scrollController,
            extendedController: pageController,
            scrollDirection: Axis.horizontal,
            pageControllerFor: (_) =>
                ssiv.SubsamplingScaleImageViewController(),
            onFailedToLoadImage: (_, _) {},
            onWidePage: (_, _, _) {},
            onTallPage: (_, _, _) {},
            onPageImageLoaded: (_) {},
            onWideSinglePageLoaded: (_) {},
            onDoublePageZoomChanged: (_, _) {},
            onDoublePageControllerChanged: (_, _, _) {},
            // As the reader does: it sets the page on show, and does not
            // rebuild.
            onPageChanged: (index) async => current.value = index,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    bool visible(int index) => tester
        .widget<ReaderPagedItem>(
          find.byWidgetPredicate(
            (w) => w is ReaderPagedItem && w.index == index,
          ),
        )
        .isVisible;

    expect(visible(0), isTrue);

    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(pageController.page, 1);
    // Built while the first page was still the one on show, it kept
    // isVisible false.
    expect(visible(1), isTrue);
  });
}
