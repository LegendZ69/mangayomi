import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/modules/manga/download/download_page_widget.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

import '../../library/local_scan_fixture.dart';

void main() {
  setUpAll(initIsarCoreForTest);

  late Directory dir;
  late Isar db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mangayomi-download-button-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  testWidgets('a chapter row keeps one watcher across rebuilds', (
    tester,
  ) async {
    final chapter = Chapter(mangaId: 1, name: 'Chapter 1', url: '/1')..id = 1;
    Widget row(int rebuild) => ProviderScope(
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
        locale: const Locale('en'),
        home: Scaffold(
          body: Column(
            children: [
              Text('$rebuild'),
              ChapterPageDownload(chapter: chapter),
            ],
          ),
        ),
      ),
    );
    Stream<List<Download>>? watched() => tester
        .widget<StreamBuilder<List<Download>>>(
          find.byType(StreamBuilder<List<Download>>),
        )
        .stream;

    await tester.pumpWidget(row(0));
    final first = watched();
    for (var i = 1; i <= 3; i++) {
      await tester.pumpWidget(row(i));
    }

    expect(watched(), same(first));
    await tester.pumpWidget(const SizedBox.shrink());
    // The watchers' queries answer on the real event loop: let them, or the
    // database waits on them as it closes.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  });
}
