import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

Manga _manga(String name) => Manga(
  source: 'archive',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: '',
  link: '',
  name: name,
  status: Status.unknown,
  description: '',
  isLocalArchive: true,
  sourceId: null,
  favorite: true,
);

// A file of its own: Undo writes through the database's write queue, a chain
// of futures shared by the process, and under a widget test's fake clock a
// write only gets through when the chain started in that same test (see the
// note in library_dialogs_test.dart).
void main() {
  late Directory directory;

  setUpAll(() async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('local_import_undo');
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        HistorySchema,
        UpdateSchema,
        DownloadSchema,
        SyncPreferenceSchema,
        ChangedPartSchema,
      ],
      directory: directory.path,
      name: 'local_import_undo_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    localImportPickerForTest = null;
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('Undo takes back the series the import made, and only those', (
    tester,
  ) async {
    late Manga kept;
    late List<int> made;
    isar.writeTxnSync(() {
      kept = _manga('Already there');
      isar.mangas.putSync(kept);
      made = [
        for (final name in ['[A] X', '[B] Y'])
          isar.mangas.putSync(_manga(name)),
      ];
      for (final id in [kept.id!, ...made]) {
        final chapter = Chapter(
          mangaId: id,
          name: 'c',
          archivePath: '/c/$id.cbz',
        )..manga.value = isar.mangas.getSync(id);
        isar.chapters.putSync(chapter);
        chapter.manga.saveSync();
      }
    });
    localImportPickerForTest = (itemType, {folder = false}) async => [
      '/c/[A] X.cbz',
      '/c/[B] Y.cbz',
    ];
    late BuildContext hostContext;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          // What the import would have written is in the database above.
          importArchivesFromFileProvider.overrideWith(
            (ref, arg) async =>
                LocalImportResult(mangaIds: made, chapterCount: 2),
          ),
        ],
        child: MaterialApp(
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
          home: Builder(
            builder: (context) {
              hostContext = context;
              return const Scaffold(body: Text('library'));
            },
          ),
        ),
      ),
    );
    showImportLocalDialog(hostContext, ItemType.manga);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
    // Not until all is still: the dialog spins under the question.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('2 separate series'));
    await tester.pumpAndSettle();
    expect(find.text('2 series imported'), findsOne);
    expect(isar.mangas.countSync(), 3);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(isar.mangas.where().findAllSync().map((m) => m.name), [
      'Already there',
    ]);
    expect(isar.chapters.where().findAllSync().map((c) => c.archivePath), [
      '/c/${kept.id}.cbz',
    ]);
    // The toast went with the press.
    expect(find.text('Undo'), findsNothing);
  });
}
