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
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_filter_sort_bottom_sheet.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

class _Host extends ConsumerStatefulWidget {
  const _Host(this.manga);

  final Manga manga;

  @override
  ConsumerState<_Host> createState() => _HostState();
}

class _HostState extends ConsumerState<_Host> with TickerProviderStateMixin {
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => showChapterFilterSortBottomSheet(
      context: context,
      ref: ref,
      manga: widget.manga,
      itemType: ItemType.manga,
      isLocalArchive: false,
      vsync: this,
    ),
    child: const Text('open'),
  );
}

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-chapter-sheet-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  // The groups row used to keep the filter the sheet opened with: its count
  // didn't move, and the picker ticked a hidden group again, so the next
  // change brought it back.
  testWidgets('the groups row follows the filter just applied', (tester) async {
    final manga = (await tester.runAsync(() async {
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
      );
      await db.writeTxn(() async {
        await db.mangas.put(manga);
        for (final group in ['A', 'B']) {
          final chapter = Chapter(
            mangaId: manga.id,
            name: 'Chapter $group',
            scanlator: group,
          );
          await db.chapters.put(chapter);
          chapter.manga.value = manga;
          await chapter.manga.save();
        }
      });
      return db.mangas.get(manga.id!);
    }))!;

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
          home: Scaffold(body: _Host(manga)),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.text('open')))!;
    expect(find.text(l10n.filter_scanlator_groups), findsOneWidget);
    expect(find.text('1 / 2'), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.text('open')),
    );
    await tester.runAsync(
      () => container.read(scanlatorsFilterStateProvider(manga).notifier).set([
        'A',
      ]),
    );
    await tester.pump();

    expect(find.text('1 / 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
