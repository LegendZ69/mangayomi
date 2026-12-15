import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/modules/more/data_and_storage/widgets/library_cleanup_rows.dart';
import 'package:mangayomi/router/router.dart';
import 'package:material_ui/material_ui.dart';

final _l10n = AppLocalizationsEn();

void main() {
  late Directory directory;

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
    directory = Directory.systemTemp.createTempSync('library_cleanup');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema, TrackSchema],
      directory: directory.path,
      name: 'library_cleanup_${directory.path.hashCode}',
    );
    isar.writeTxnSync(
      () => isar.mangas.putSync(
        Manga(
          source: 'src',
          author: '',
          artist: '',
          genre: const [],
          imageUrl: '',
          lang: 'en',
          link: '/browsed',
          name: 'Browsed',
          status: Status.unknown,
          description: '',
          sourceId: 1,
          favorite: false,
        ),
      ),
    );
  });

  tearDown(() async {
    if (isar.isOpen) await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('a clean the database refused says so, not that it was done', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: navigatorKey,
          builder: BotToastInit(),
          navigatorObservers: [BotToastNavigatorObserver()],
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: LibraryCleanupRows()),
        ),
      ),
    );
    await tester.tap(find.text(_l10n.clean_database));
    await tester.pumpAndSettle();
    // Any write now fails, as every one does on a full database.
    await tester.runAsync(() => isar.close());

    await tester.tap(find.text(_l10n.remove));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(tester.takeException(), isNull);
    expect(find.text(_l10n.cleaned_database(1)), findsNothing);
    expect(find.text(_l10n.error_reports_banner_action), findsOneWidget);

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });
}
