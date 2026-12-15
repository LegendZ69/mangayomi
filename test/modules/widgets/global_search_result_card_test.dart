import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/widgets/global_search_result_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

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
    directory = Directory.systemTemp.createTempSync('search_result_card');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema],
      directory: directory.path,
      name: 'search_result_card_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('an in-library custom cover keeps the card at cover size', (
    tester,
  ) async {
    // Far taller than a cover: left to its own size it drew 400 tall.
    final tall = img.encodePng(img.Image(width: 100, height: 400));
    isar.writeTxnSync(
      () => isar.mangas.putSync(
        Manga(
          source: 'src',
          author: '',
          artist: '',
          genre: const [],
          imageUrl: '',
          lang: 'en',
          link: '/a',
          name: 'A',
          status: Status.unknown,
          description: '',
          sourceId: 1,
          favorite: true,
          customCoverImage: tall,
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.light,
            colors: FlexColor.schemesList[2].light,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: GlobalSearchResultCard(
                manga: MManga(name: 'A', link: '/a'),
                source: Source(id: 1, name: 'src', lang: 'en'),
                padding: EdgeInsets.zero,
                onActivate: () {},
              ),
            ),
          ),
        ),
      ),
    );
    // Isar's answer and the decode both arrive on real time.
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }

    expect(tester.getSize(find.byType(Image)), const Size(110, 150));
    expect(
      find.ancestor(of: find.byType(Image), matching: find.byType(ClipRRect)),
      findsOneWidget,
      reason: 'rounded like the network cover',
    );
  });
}
