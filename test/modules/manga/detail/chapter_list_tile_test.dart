import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_list_tile_widget.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-chapter-tile-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  final manga = Manga(
    id: 1,
    source: 'Demo',
    author: '',
    artist: '',
    genre: const [],
    imageUrl: null,
    lang: 'en',
    link: '/series',
    name: 'Series',
    status: Status.ongoing,
    description: '',
    sourceId: null,
  );

  Future<void> pumpRow(WidgetTester tester, Chapter chapter) async {
    // A phone.
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ChapterListTileWidget(
              chapterList: const [],
              chapter: chapter,
              manga: manga,
              allChapters: [chapter],
              sourceExist: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  // The upload date is whatever text the extension gave.
  for (final dateUpload in ['NaN', '12 March 2024', '0', '-1']) {
    testWidgets('an upload date of "$dateUpload" shows no date', (
      tester,
    ) async {
      await pumpRow(
        tester,
        Chapter(mangaId: 1, name: 'Chapter 1', dateUpload: dateUpload),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Chapter 1'), findsOneWidget);
      // 0 is how Mihon sources say "unknown": not 1 January 1970.
      expect(find.textContaining(RegExp('19(69|70)')), findsNothing);
    });
  }

  testWidgets('a long group name gives way on a phone', (tester) async {
    await pumpRow(
      tester,
      Chapter(
        mangaId: 1,
        name: 'Chapter 1',
        // Test glyphs are as wide as they are tall: the date is left out so
        // that what is left fits as it does in a real font.
        lastPageRead: '12',
        scanlator: 'Operation Alfheim, Galaxy Degen Scans and Friends',
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      find.text('Operation Alfheim, Galaxy Degen Scans and Friends'),
      findsOneWidget,
    );
  });
}
