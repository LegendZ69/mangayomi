import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/core/navigation/app_navigator.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/local_scan_report.dart';
import 'package:mangayomi/modules/library/widgets/local_scan_report_sheet.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shiori/shiori.dart';

import 'local_scan_fixture.dart';

Manga _series(
  int id,
  String name, {
  bool favorite = false,
  ItemType itemType = ItemType.manga,
}) => Manga(
  id: id,
  favorite: favorite,
  source: 'local',
  author: '',
  artist: '',
  genre: [],
  imageUrl: '',
  lang: '',
  link: 'local/$name',
  name: name,
  status: Status.unknown,
  description: '',
  isLocalArchive: true,
  itemType: itemType,
  sourceId: null,
);

const _skip = LocalScanSkip(
  path: '/local/Papers',
  reason: LocalScanSkipReason.noSupportedContent,
  detail: '.pdf',
);

void main() {
  final en = AppLocalizationsEn();

  setUpAll(initIsarCoreForTest);

  group('localScanSummary', () {
    test('says what was added', () {
      expect(
        localScanSummary(
          en,
          const LocalScanReport(addedMangaIds: [1, 2], addedChapters: 14),
        ),
        '2 series and 14 chapters added',
      );
    });

    test('folders skipped by every scan do not make the folders any less up '
        'to date', () {
      expect(
        localScanSummary(en, const LocalScanReport(skipped: [_skip, _skip])),
        'Local folders are up to date\n2 folders skipped',
      );
      expect(
        localScanSummary(en, const LocalScanReport(skipped: [_skip])),
        'Local folders are up to date\n1 folder skipped',
      );
    });

    test('says so when there is nothing to say', () {
      expect(
        localScanSummary(en, const LocalScanReport(seriesSeen: 41)),
        'Local folders are up to date',
      );
      expect(const LocalScanReport(seriesSeen: 41).hasDetails, isFalse);
    });

    test('names what was removed, gone, and what could not be read', () {
      expect(
        localScanSummary(en, const LocalScanReport(removedCount: 1)),
        '1 missing series removed',
      );
      expect(
        localScanSummary(en, const LocalScanReport(removedCount: 3)),
        '3 missing series removed',
      );
      expect(
        localScanSummary(
          en,
          const LocalScanReport(
            addedMangaIds: [1],
            addedChapters: 1,
            removedCount: 2,
            skipped: [_skip],
            missingMangaIds: [7],
            unavailableFolders: [
              LocalScanUnavailableFolder(
                name: 'Shelf',
                path: '/mnt/shelf',
                reason: LocalFolderUnavailableReason.notFound,
              ),
            ],
          ),
        ),
        '1 series and 1 chapter added\n'
        '2 missing series removed\n'
        '1 folder skipped\n'
        '1 series is no longer on disk\n'
        '1 local folder is unavailable',
      );
    });
  });

  test('the reports of each local folder merge into one', () {
    final at = DateTime(2026, 1, 2, 12, 3);
    final merged =
        const LocalScanReport(
              addedMangaIds: [1],
              addedChapters: 2,
              removedCount: 1,
              seriesSeen: 3,
              skipped: [_skip],
            )
            .merge(
              const LocalScanReport(
                addedMangaIds: [4],
                addedChapters: 5,
                removedCount: 2,
                seriesSeen: 6,
                missingMangaIds: [9],
                unavailableFolders: [
                  LocalScanUnavailableFolder(
                    name: 'Shelf',
                    path: '/mnt/shelf',
                    reason: LocalFolderUnavailableReason.notFound,
                  ),
                ],
              ),
            )
            .finished(at);

    expect(merged.addedMangaIds, [1, 4]);
    expect(merged.addedChapters, 7);
    expect(merged.removedCount, 3);
    expect(merged.seriesSeen, 9);
    expect(merged.skipped, [_skip]);
    expect(merged.missingMangaIds, [9]);
    expect(merged.unavailableFolders.single.name, 'Shelf');
    expect(merged.finishedAt, at);
    expect(merged.hasDetails, isTrue);
  });

  test('each reason reads as a line', () {
    String reason(LocalScanSkipReason reason, [String? detail]) =>
        localScanSkipReason(
          en,
          LocalScanSkip(path: '/local/X', reason: reason, detail: detail),
        );
    expect(reason(LocalScanSkipReason.emptyFolder), 'The folder is empty');
    expect(
      reason(LocalScanSkipReason.noSupportedContent),
      'No images, archives, videos or EPUB files',
    );
    expect(
      reason(LocalScanSkipReason.noSupportedContent, '.pdf, .txt'),
      'No images, archives, videos or EPUB files · .pdf, .txt',
    );
    expect(
      reason(LocalScanSkipReason.tooFewImages),
      'Fewer than two page images',
    );
    expect(
      reason(LocalScanSkipReason.nestedTooDeep),
      'Its files are more than one folder deep',
    );
    expect(
      reason(LocalScanSkipReason.unreadable, 'bad header'),
      'Could not be read: bad header',
    );
    expect(
      localScanUnavailableReason(
        en,
        const LocalScanUnavailableFolder(
          name: 'Shelf',
          path: '/mnt/shelf',
          reason: LocalFolderUnavailableReason.notFound,
          seriesCount: 3,
        ),
      ),
      'This local folder was not found. Is its drive connected? · '
      '3 series cannot be opened',
    );
  });

  group('what a scan reports', () {
    testWidgets('a gone browse-only series is auto-removed while a gone '
        'library favorite stays behind missing confirmation', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await scan.file('GoneBrowse/Chapter 1/001.png', png);
        await scan.file('GoneFavorite/Chapter 1/001.png', png);
        await scan.file('Kept/Chapter 1/001.png', png);
        await scan.file('Emptied/Chapter 1/001.png', png);
        final first = await scan.run();
        expect(first.missingMangaIds, isEmpty);
        expect(first.removedCount, 0);
        expect(first.finishedAt, isNotNull);
        expect(scan.container.read(localScanStateProvider).running, isFalse);

        final goneBrowseId = scan.manga('local/GoneBrowse').id!;
        final goneFavorite = scan.manga('local/GoneFavorite');
        isar.writeTxnSync(
          () => isar.mangas.putSync(goneFavorite..favorite = true),
        );

        await Directory(
          p.join(scan.localPath, 'GoneBrowse'),
        ).delete(recursive: true);
        await Directory(
          p.join(scan.localPath, 'GoneFavorite'),
        ).delete(recursive: true);
        // Still there, with nothing left to read in it.
        await Directory(p.join(scan.localPath, 'Emptied', 'Chapter 1'))
            .delete(recursive: true);
        final report = await scan.run();

        // Browse-only orphan is pruned along with its chapters.
        expect(report.removedCount, 1);
        expect(isar.mangas.getSync(goneBrowseId), isNull);
        expect(
          isar.chapters.filter().mangaIdEqualTo(goneBrowseId).findAllSync(),
          isEmpty,
        );

        // Library favorite stays for explicit confirmation under Details.
        expect(report.missingMangaIds, [goneFavorite.id]);
        expect(report.unavailableFolders, isEmpty);
        expect(report.skipped.single.name, 'Emptied');
        expect(report.skipped.single.reason, LocalScanSkipReason.emptyFolder);
        expect(scan.chapterPaths('local/GoneFavorite'), [
          'local/GoneFavorite/Chapter 1',
        ]);
        // Asked again before a removal, the favorite is still gone.
        expect(
          (await localSeriesStillMissing([
            scan.manga('local/GoneFavorite'),
            scan.manga('local/Kept'),
          ])).map((m) => m.name),
          ['GoneFavorite'],
        );
      });
      await clearToasts(tester);
    });

    testWidgets('duplicate browse-only rows for a deleted file are all '
        'pruned and a null-link row does not abort the scan', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await scan.file('Kept/Chapter 1/001.png', png);
        await scan.file('OneShot.cbz', cbz(['001.png']));
        await scan.run();

        // Insert a duplicate browse-only row for OneShot.cbz and a corrupt
        // local row with a null link.
        isar.writeTxnSync(() {
          isar.mangas.putAllSync([
            Manga(
              favorite: false,
              source: 'local',
              author: '',
              artist: '',
              genre: [],
              imageUrl: '',
              lang: '',
              link: 'local/OneShot.cbz',
              name: 'OneShot',
              status: Status.unknown,
              description: '',
              isLocalArchive: true,
              itemType: ItemType.manga,
              sourceId: null,
            ),
            Manga(
              favorite: false,
              source: 'local',
              author: '',
              artist: '',
              genre: [],
              imageUrl: '',
              lang: '',
              link: null,
              name: 'Broken',
              status: Status.unknown,
              description: '',
              isLocalArchive: true,
              itemType: ItemType.manga,
              sourceId: null,
            ),
          ]);
        });

        await File(p.join(scan.localPath, 'OneShot.cbz')).delete();
        final report = await scan.run();

        expect(report.removedCount, 2);
        expect(report.missingMangaIds, isEmpty);
        expect(
          isar.mangas.filter().linkEqualTo('local/OneShot.cbz').findAllSync(),
          isEmpty,
        );
        expect(scan.manga('local/Kept').name, 'Kept');
      });
      await clearToasts(tester);
    });

    testWidgets('with its whole local folder away, a series is unavailable, '
        'never missing', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final shelf = await Directory.systemTemp.createTemp('local-shelf-');
        addTearDown(() async {
          if (await shelf.exists()) await shelf.delete(recursive: true);
        });
        final scan = await LocalScanFixture.open(
          folders: [LocalFolder(name: 'Shelf', path: shelf.path)],
        );
        await scan.file('Show/Episode 1.mp4', [0], root: shelf.path);
        await scan.file('Comic/Chapter 1/001.png', png);
        expect((await scan.run()).addedMangaIds, hasLength(2));

        // The drive is unplugged; the app's own folder is emptied.
        await shelf.delete(recursive: true);
        await Directory(p.join(scan.localPath, 'Comic'))
            .delete(recursive: true);
        final report = await scan.run();

        expect(report.missingMangaIds, isEmpty);
        expect(report.removedCount, 0);
        final byName = {for (final f in report.unavailableFolders) f.name: f};
        expect(byName.keys.toSet(), {'Shelf', 'local'});
        expect(byName['Shelf']!.reason, LocalFolderUnavailableReason.notFound);
        expect(byName['Shelf']!.seriesCount, 1);
        // Listed as empty: emptied or unreadable, which look the same.
        expect(
          byName['local']!.reason,
          LocalFolderUnavailableReason.emptyOrUnreadable,
        );
        expect(byName['local']!.seriesCount, 1);
        expect(scan.mangas, hasLength(2));
      });
      await clearToasts(tester);
    });

    testWidgets('the app\'s own folder, never used, is not called '
        'unavailable', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await Directory(scan.localPath).delete(recursive: true);

        final report = await scan.run();

        expect(report.unavailableFolders, isEmpty);
        expect(report.hasDetails, isFalse);
      });
      await clearToasts(tester);
    });

    testWidgets('an epub that cannot be read is listed', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        // Not an epub at all. (Under test the Rust parser is not loaded
        // either: any epub fails here, which is the case being tested.)
        await scan.file('Novel/Vol 3.epub', [0]);

        final report = await scan.run();

        expect(report.skipped.single.name, 'Vol 3.epub');
        expect(report.skipped.single.reason, LocalScanSkipReason.unreadable);
      });
      await clearToasts(tester);
    });

    testWidgets('new series wait outside the library unless the setting '
        'says otherwise', (tester) async {
      await pumpToastHost(tester);
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await scan.file('Before/001.png', png);
        await scan.file('Before/002.png', png);
        await scan.run();
        expect(scan.manga('local/Before').favorite, isFalse);

        isar.writeTxnSync(
          () => isar.settings.putSync(
            isar.settings.getSync(227)!..autoAddLocalSeriesToLibrary = true,
          ),
        );
        await scan.file('After.cbz', cbz(['001.png']));
        await scan.run();

        final after = scan.manga('local/After.cbz');
        expect(after.favorite, isTrue);
        expect(after.dateAdded, isNotNull);
        // Only what the scan creates: a series found earlier is left alone.
        expect(scan.manga('local/Before').favorite, isFalse);
      });
      await clearToasts(tester);
    });

    test('the setting is off by default, also for settings written before '
        'it existed', () {
      expect(Settings().autoAddLocalSeriesToLibrary, isNull);
      final json = Settings().toJson()..remove('autoAddLocalSeriesToLibrary');
      expect(Settings.fromJson(json).autoAddLocalSeriesToLibrary, isNull);
      final on = Settings()..autoAddLocalSeriesToLibrary = true;
      expect(
        Settings.fromJson(on.toJson()).autoAddLocalSeriesToLibrary,
        isTrue,
      );
    });
  });

  group('the report sheet', () {
    late BuildContext hostContext;

    Widget host(Widget home) => ProviderScope(
      child: MaterialApp(
        theme: buildShioriTheme(
          brightness: Brightness.light,
          colors: FlexColor.schemesList[2].light,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        // The app's own: where a toast's "Details" finds a place to open.
        navigatorKey: navigatorKey,
        builder: BotToastInit(),
        navigatorObservers: [BotToastNavigatorObserver()],
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            hostContext = context;
            return Scaffold(body: home);
          },
        ),
      ),
    );

    Finder header(String text) => find.text(text, findRichText: true);

    const report = LocalScanReport(
      addedMangaIds: [1, 2],
      addedChapters: 14,
      seriesSeen: 41,
      skipped: [
        _skip,
        LocalScanSkip(
          path: '/local/Empty',
          reason: LocalScanSkipReason.emptyFolder,
        ),
      ],
      missingMangaIds: [3],
      unavailableFolders: [
        LocalScanUnavailableFolder(
          name: 'Shelf',
          path: '/mnt/shelf',
          reason: LocalFolderUnavailableReason.notFound,
          seriesCount: 3,
        ),
      ],
    );

    testWidgets('lists each part under a header with its count', (
      tester,
    ) async {
      var addAll = 0;
      await tester.pumpWidget(
        host(
          LocalScanReportView(
            report: report,
            added: [
              _series(1, '[Circle] Gallery'),
              _series(2, 'Film', favorite: true, itemType: ItemType.anime),
            ],
            missing: [_series(3, 'Gone')],
            onAddAll: () => addAll++,
            onRemoveMissing: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(header('Added · 2'), findsOne);
      expect(find.text('2 series and 14 chapters added'), findsOne);
      expect(find.text('[Circle] Gallery'), findsOne);
      expect(find.text('Anime · In library'), findsOne);
      expect(header('Skipped · 2'), findsOne);
      expect(find.text('Papers'), findsOne);
      expect(
        find.text('No images, archives, videos or EPUB files · .pdf'),
        findsOne,
      );
      expect(find.text('The folder is empty'), findsOne);

      await tester.scrollUntilVisible(find.text('Shelf'), 200);
      expect(header('No longer on disk · 1'), findsOne);
      expect(find.text('Gone'), findsOne);
      expect(find.text('Remove'), findsOne);
      expect(header('Unavailable folders · 1'), findsOne);
      expect(find.textContaining('Is its drive connected?'), findsOne);

      await tester.scrollUntilVisible(find.text('Add all to library'), -200);
      await tester.tap(find.text('Add all to library'));
      expect(addAll, 1);
    });

    testWidgets('offers nothing to add once every added series is in the '
        'library', (tester) async {
      await tester.pumpWidget(
        host(
          LocalScanReportView(
            report: const LocalScanReport(addedMangaIds: [1], addedChapters: 1),
            added: [_series(1, 'Gallery', favorite: true)],
            missing: const [],
            onAddAll: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(header('Added · 1'), findsOne);
      expect(find.text('Add all to library'), findsNothing);
    });

    testWidgets('with nothing to list, says the folders are up to date and '
        'what would change that', (tester) async {
      await tester.pumpWidget(
        host(
          const LocalScanReportView(
            report: LocalScanReport(seriesSeen: 41),
            added: [],
            missing: [],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ShioriEmptyState), findsOne);
      expect(find.text('Local folders are up to date'), findsOne);
      expect(find.textContaining('scan again'), findsOne);
      expect(header('Added · 0'), findsNothing);
    });

    testWidgets('a scan asked for says what it found, with the list behind '
        'Details; a quiet one only speaks of new series', (tester) async {
      await tester.runAsync(() async {
        final scan = await LocalScanFixture.open();
        await scan.file('Gallery/001.png', png);
        await scan.file('Gallery/002.png', png);
        await scan.file('Papers/a.pdf', [0]);
      });
      late WidgetRef hostRef;
      await tester.pumpWidget(
        host(
          Consumer(
            builder: (context, ref, _) {
              hostRef = ref;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      /// Scans in real time, as the disk and the database need, then draws
      /// the toast.
      Future<LocalScanReport?> scan({bool quiet = false}) async {
        final report = await tester.runAsync(
          () => runLocalScanWithReport(hostRef, quiet: quiet),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        return report;
      }

      final first = await scan();
      expect(first!.addedMangaIds, hasLength(1));
      expect(
        find.text('1 series and 1 chapter added\n1 folder skipped'),
        findsOne,
      );

      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.text('Local folders scan'), findsOne);
      expect(find.text('Gallery'), findsOne);
      expect(find.text('Papers'), findsOne);
      expect(find.text('Add all to library'), findsOne);
      Navigator.of(hostContext, rootNavigator: true).pop();
      await tester.pumpAndSettle();

      // The scan at launch: nothing new, nothing said.
      final quiet = await scan(quiet: true);
      expect(quiet!.addedMangaIds, isEmpty);
      expect(quiet.skipped, hasLength(1));
      expect(find.textContaining('folder skipped'), findsNothing);

      // Asked for, the same outcome is said.
      await scan();
      expect(
        find.text('Local folders are up to date\n1 folder skipped'),
        findsOne,
      );
      BotToast.cleanAll();
      await tester.pumpAndSettle();
    });

    testWidgets('a second scan asked for while the first is starting joins '
        'it', (tester) async {
      late LocalScanFixture fixture;
      await tester.runAsync(() async {
        fixture = await LocalScanFixture.open();
        await fixture.file('Gallery/001.png', png);
        await fixture.file('Gallery/002.png', png);
      });
      late WidgetRef hostRef;
      await tester.pumpWidget(
        host(
          Consumer(
            builder: (context, ref, _) {
              hostRef = ref;
              return const SizedBox.expand();
            },
          ),
        ),
      );

      // Two taps before the first scan has said it is running: the first is
      // replaced before it writes anything, and both are told the outcome.
      final reports = await tester.runAsync(
        () => Future.wait([
          runLocalScanWithReport(hostRef),
          runLocalScanWithReport(hostRef),
        ]),
      );

      expect(reports!.nonNulls, hasLength(2));
      expect(fixture.mangas, hasLength(1));
      BotToast.cleanAll();
      await tester.pumpAndSettle();
    });

    // One test for the whole flow, and the last of the file: the write queue
    // is a chain of futures shared by the process, and a later test's write
    // would wait on a future that belongs to this one's fake clock.
    testWidgets('Remove asks first and leaves everything on Cancel; Add all '
        'is taken back by Undo', (tester) async {
      late LocalScanFixture scan;
      late Manga gone;
      late Manga added;
      await tester.runAsync(() async {
        scan = await LocalScanFixture.open(fullDatabase: true);
        isar.writeTxnSync(() {
          gone = _series(3, 'Gone');
          added = _series(4, 'Gallery')..dateAdded = 1;
          isar.mangas.putAllSync([gone, added]);
        });
      });
      await tester.pumpWidget(host(const SizedBox.expand()));
      showLocalScanReportSheet(
        hostContext,
        const LocalScanReport(
          addedMangaIds: [4],
          addedChapters: 1,
          missingMangaIds: [3],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Local folders scan'), findsOne);
      expect(find.text('Gone'), findsOne);

      // Remove: a confirmation, since history goes with the series.
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Remove 1 entries'), findsOne);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Gone'), findsOne);
      expect(isar.mangas.getSync(3), isNotNull);

      /// Lets the database and the disk answer. Their answers arrive in
      /// real time and are acted on in the test's own: one after the other,
      /// until the sheet shows [done]. (The sheet, not the database: it is
      /// redrawn a turn after the write lands.)
      Future<void> settle(bool Function() done) async {
        for (var i = 0; i < 1000 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      // Add all: at once, with Undo in its toast.
      await tester.tap(find.text('Add all to library'));
      await settle(() => find.text('Add all to library').evaluate().isEmpty);
      expect(isar.mangas.getSync(4)!.favorite, isTrue);
      expect(isar.mangas.getSync(4)!.dateAdded, greaterThan(1));
      expect(find.text('Add all to library'), findsNothing);
      expect(find.text('Manga · In library'), findsOne);
      expect(find.text('1 series added to the library'), findsOne);

      await tester.tap(find.text('Undo'));
      await settle(() => find.text('Add all to library').evaluate().isNotEmpty);
      expect(isar.mangas.getSync(4)!.favorite, isFalse);
      expect(isar.mangas.getSync(4)!.dateAdded, 1);
      expect(find.text('Add all to library'), findsOne);

      // Remove, confirmed: the series whose folder is gone, and only it.
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ShioriButton, 'Remove'));
      await settle(() => find.text('Gone').evaluate().isEmpty);
      expect(isar.mangas.getSync(3), isNull);
      expect(isar.mangas.getSync(4), isNotNull);
      expect(find.text('Gone'), findsNothing);
      expect(scan.mangas, hasLength(1));

      BotToast.cleanAll();
      await tester.pumpAndSettle();
    });
  });
}
