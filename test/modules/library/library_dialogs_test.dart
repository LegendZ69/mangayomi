import 'dart:async';
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shiori/shiori.dart';

/// Counts the routes popped, to tell one pop of the dialog from a second one
/// that takes the page under it.
class _Pops extends NavigatorObserver {
  int count = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => count++;
}

Manga _manga(String name) => Manga(
  source: 'src',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: '/$name',
  name: name,
  status: Status.unknown,
  description: '',
  sourceId: 1,
  favorite: true,
);

void main() {
  late BuildContext hostContext;
  late WidgetRef hostRef;

  /// A page that keeps the library's selection alive, as the library screen
  /// does, and hands back what the dialogs are opened with.
  Widget host({
    List<Override> overrides = const [],
    NavigatorObserver? observer,
  }) => ProviderScope(
    // As in main.dart: a provider that failed is not run again behind the
    // reader's back.
    retry: (_, _) => null,
    overrides: overrides,
    child: MaterialApp(
      theme: buildShioriTheme(
        brightness: Brightness.light,
        colors: FlexColor.schemesList[2].light,
        tintSurfaces: false,
        blendLevel: 10,
        density: ShioriDensity.phone,
      ),
      builder: BotToastInit(),
      navigatorObservers: [BotToastNavigatorObserver(), ?observer],
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Consumer(
        builder: (context, ref, _) {
          hostContext = context;
          hostRef = ref;
          ref.watch(mangasListStateProvider);
          ref.watch(isLongPressedStateProvider);
          return const Scaffold(body: Text('library'));
        },
      ),
    ),
  );

  ShioriButton button(WidgetTester tester, String label) =>
      tester.widget<ShioriButton>(find.widgetWithText(ShioriButton, label));

  group('import local files', () {
    // The system picker cannot open here: one file, as if picked.
    setUp(
      () => localImportPickerForTest = (itemType, {folder = false}) async => [
        '/comics/empty.zip',
      ],
    );

    tearDown(() {
      localImportPickerForTest = null;
      CrashReports.resetForTest();
    });

    testWidgets('a failed import hands the dialog back', (tester) async {
      var runs = 0;
      await tester.pumpWidget(
        host(
          overrides: [
            importArchivesFromFileProvider.overrideWith((ref, arg) {
              runs++;
              return Future<LocalImportResult>.error(
                Exception('No images found in archive: empty.zip'),
              );
            }),
          ],
        ),
      );
      showImportLocalDialog(hostContext, ItemType.manga);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The error is caught and said, not left to lock the dialog.
      expect(tester.takeException(), isNull);
      expect(runs, 1);
      expect(find.textContaining('No images found in archive'), findsOne);
      expect(find.byType(ShioriLoading), findsNothing);
      expect(button(tester, 'Files').onPressed, isNotNull);
      expect(button(tester, 'Cancel').onPressed, isNotNull);

      // Another file can be tried: the failed run is not handed out again.
      await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(runs, 2);

      await tester.tap(find.widgetWithText(ShioriButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Import Local file'), findsNothing);

      // The error toasts time out.
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });

    testWidgets('a finished import closes the dialog', (tester) async {
      await tester.pumpWidget(
        host(
          overrides: [
            importArchivesFromFileProvider.overrideWith(
              (ref, arg) async => const LocalImportResult(),
            ),
          ],
        ),
      );
      showImportLocalDialog(hostContext, ItemType.manga);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ShioriButton, 'Files'));
      await tester.pumpAndSettle();

      expect(find.text('Import Local file'), findsNothing);
    });

    testWidgets('every format the dialog names can be picked', (tester) async {
      await tester.pumpWidget(host());
      showImportLocalDialog(hostContext, ItemType.manga);
      await tester.pumpAndSettle();

      expect(find.text('.cbz, .zip, .cbr, .rar, .cbt, .tar'), findsOne);
      expect(
        importFileExtensions(ItemType.manga),
        containsAll(['zip', 'cbz', 'rar', 'cbr', 'cbt', 'tar']),
      );
    });
  });

  group('remove from library', () {
    late Directory directory;
    late Manga first;
    late Manga second;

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
      directory = Directory.systemTemp.createTempSync('library_dialogs');
      isar = await Isar.open(
        [MangaSchema, ChapterSchema],
        directory: directory.path,
        name: 'library_dialogs_${directory.path.hashCode}',
      );
      first = _manga('First');
      second = _manga('Second');
      isar.writeTxnSync(() => isar.mangas.putAllSync([first, second]));
    });

    tearDown(() async {
      await isar.close(deleteFromDisk: true);
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    /// Opens the dialog over a selection of both entries, "From library" on.
    Future<void> openOnSelection(WidgetTester tester) async {
      hostRef.read(mangasListStateProvider.notifier)
        ..update(first)
        ..update(second);
      hostRef.read(isLongPressedStateProvider.notifier).update(true);
      showDeleteMangaDialog(
        context: hostContext,
        ref: hostRef,
        itemType: ItemType.manga,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('From library'));
      await tester.pump();
    }

    bool favorite(Manga manga) => isar.mangas.getSync(manga.id!)!.favorite!;

    // One test for the whole flow: the write queue is a chain of futures
    // shared by the process, and a second test's write would wait on a future
    // that belongs to the first one's fake clock.
    testWidgets('Remove runs once, and the dialog stays until it is done', (
      tester,
    ) async {
      final pops = _Pops();
      await tester.pumpWidget(host(observer: pops));
      await openOnSelection(tester);

      // Holds the database's write queue, as a slow removal would.
      final gate = Completer<void>();
      unawaited(dbWriteQueue.run(() => gate.future));

      // Both presses land before the frame that takes the button away.
      await tester.tap(find.widgetWithText(ShioriButton, 'Remove'));
      await tester.tap(
        find.widgetWithText(ShioriButton, 'Remove'),
        warnIfMissed: false,
      );
      await tester.pump();

      expect(find.byType(ShioriLoading), findsOne);
      expect(find.widgetWithText(ShioriButton, 'Remove'), findsNothing);
      expect(button(tester, 'Cancel').onPressed, isNull);
      // Neither Cancel nor back closes it under the removal.
      await tester.tap(
        find.widgetWithText(ShioriButton, 'Cancel'),
        warnIfMissed: false,
      );
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('From library'), findsOne);
      expect(pops.count, 0);

      gate.complete();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // The dialog went, once, and took nothing with it.
      expect(pops.count, 1);
      expect(find.text('From library'), findsNothing);
      expect(find.text('library'), findsOne);
      expect(favorite(first), isFalse);
      expect(favorite(second), isFalse);
      expect(hostRef.read(mangasListStateProvider), isEmpty);
      expect(hostRef.read(isLongPressedStateProvider), isFalse);
    });
  });

  group('deleteLocalChapterFiles', () {
    late Directory series;

    setUp(() => series = Directory.systemTemp.createTempSync('local_series'));

    tearDown(() {
      if (series.existsSync()) series.deleteSync(recursive: true);
    });

    test('deletes an archive chapter and a folder-of-images chapter', () {
      final archive = File(p.join(series.path, 'Chapter 1.cbz'))
        ..writeAsBytesSync([1, 2, 3]);
      final folder = Directory(p.join(series.path, 'Chapter 2'))..createSync();
      File(p.join(folder.path, '001.jpg')).writeAsBytesSync([1]);
      File(p.join(folder.path, '002.jpg')).writeAsBytesSync([2]);

      deleteLocalChapterFiles(archive.path);
      deleteLocalChapterFiles(folder.path);

      expect(archive.existsSync(), isFalse);
      expect(folder.existsSync(), isFalse);
      // Nothing is left behind, so the caller can drop the series folder.
      expect(series.listSync(), isEmpty);
    });

    test('a picked folder loses its pages only, and is kept when asked even '
        'once empty', () {
      final page = File(p.join(series.path, '001.jpg'))..writeAsBytesSync([1]);
      final notes = File(p.join(series.path, 'notes.txt'))
        ..writeAsBytesSync([1]);
      final nested = Directory(p.join(series.path, 'RAW'))..createSync();
      final nestedPage = File(p.join(nested.path, '001.jpg'))
        ..writeAsBytesSync([1]);

      deleteLocalPickedFolderPages(series.path);

      expect(page.existsSync(), isFalse);
      expect(notes.existsSync(), isTrue);
      expect(nestedPage.existsSync(), isTrue);

      notes.deleteSync();
      nested.deleteSync(recursive: true);
      File(p.join(series.path, '002.jpg')).writeAsBytesSync([2]);
      // A configured local folder, picked itself.
      deleteLocalPickedFolderPages(series.path, keepFolder: true);
      expect(series.existsSync(), isTrue);
      expect(series.listSync(), isEmpty);
    });

    test('a chapter whose files are already gone is not an error', () {
      expect(
        () => deleteLocalChapterFiles(p.join(series.path, 'missing.cbz')),
        returnsNormally,
      );
    });
  });
}
