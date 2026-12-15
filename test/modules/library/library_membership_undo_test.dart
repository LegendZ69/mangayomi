import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/utils/library_membership.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_header_action.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/router/router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

// A file of its own: Undo writes through the database's write queue, a chain
// of futures shared by the process, and under a widget test's fake clock a
// write only gets through when the chain started in that same test.
void main() {
  late Directory dir;

  setUpAll(() async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
    dir = await Directory.systemTemp.createTemp('mangayomi-membership-undo-');
    isar = await StorageProvider().initDB(dir.path);
  });

  tearDownAll(() async {
    await isar.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  testWidgets('the heart says the series left, and Undo brings it back', (
    tester,
  ) async {
    final manga = Manga(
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
      favorite: true,
      dateAdded: 1000,
      categories: [3],
    );
    isar.writeTxnSync(() => isar.mangas.putSync(manga));
    Manga reread() => isar.mangas.getSync(manga.id!)!;
    // Isar answers on the real event loop, which the fake clock does not
    // turn: let it until [done], drawing what followed each time.
    Future<void> settleUntil(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: buildShioriTheme(
          brightness: Brightness.light,
          colors: FlexColor.schemesList[2].light,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        builder: BotToastInit(),
        navigatorObservers: [BotToastNavigatorObserver()],
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            // As the series page wires its heart.
            child: DetailHeaderAction(
              icon: Symbols.favorite_rounded,
              label: 'In library',
              active: true,
              onPressed: () => setInLibraryWithUndo(manga, inLibrary: false),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('In library'));
    await settleUntil(
      () => find.text('Removed from library').evaluate().isNotEmpty,
    );
    expect(find.text('Removed from library'), findsOneWidget);
    expect(reread().favorite, isFalse);
    expect(reread().dateAdded, 0);

    await tester.tap(find.text('Undo'));
    await settleUntil(() => reread().favorite!);
    expect(tester.takeException(), isNull);
    expect(reread().favorite, isTrue);
    expect(reread().dateAdded, 1000);
    expect(reread().categories, [3]);
    // The toast went with the press.
    expect(find.text('Undo'), findsNothing);
  });
}
