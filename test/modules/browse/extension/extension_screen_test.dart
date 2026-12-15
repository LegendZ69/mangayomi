import 'dart:async';
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/extension/extension_screen.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/fetch_item_sources.dart';
import 'package:shiori/shiori.dart';

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-extensions-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  setUp(() => db.writeTxn(() => db.sources.clear()));

  Source installed(int id, {bool pending = false}) => Source(
    id: id,
    name: 'Source ${id.toString().padLeft(2, '0')}',
    lang: 'en',
    isAdded: true,
    isActive: true,
    version: '1.0.0',
    versionLast: pending ? '1.1.0' : '1.0.0',
    sourceCode: 'code',
    itemType: ItemType.manga,
  );

  // Isar's async calls need real time, which a widget test only gives
  // through runAsync.
  Future<void> putSources(WidgetTester tester, List<Source> sources) =>
      tester.runAsync(() => db.writeTxn(() => db.sources.putAll(sources)));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Every build of fetchItemSourcesListProvider, by its arguments; an
  /// extension's run waits on its completer in [pending] when there is one.
  final calls = <({int? id, bool reFresh, ItemType itemType})>[];
  final pending = <int, Completer<void>>{};

  Widget harness(ValueNotifier<bool> shown) => ProviderScope(
    overrides: [
      fetchItemSourcesListProvider.overrideWith((ref, args) {
        calls.add(args);
        return pending[args.id]?.future ?? Future<void>.value();
      }),
    ],
    child: MaterialApp(
      builder: BotToastInit(),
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
        body: ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (_, isShown, _) => isShown
              ? const ExtensionScreen(query: '', itemType: ItemType.manga)
              : const SizedBox.shrink(),
        ),
      ),
    ),
  );

  setUp(() {
    calls.clear();
    pending.clear();
  });

  void useView(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('Update all goes on once the page is left', (tester) async {
    useView(tester);
    await putSources(tester, [
      installed(1, pending: true),
      installed(2, pending: true),
    ]);
    pending[1] = Completer<void>();
    pending[2] = Completer<void>();
    final shown = ValueNotifier(true);
    await tester.pumpWidget(harness(shown));
    await settle(tester);
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ExtensionScreen)),
    )!;
    final reportsBefore = CrashReports.reports.length;

    await tester.tap(find.text(l10n.update_all));
    await tester.pump();
    expect(calls.map((c) => c.id), contains(1));

    // The reader moves to another tab: the page is disposed mid-run.
    shown.value = false;
    await tester.pump();
    pending[1]!.complete();
    await settle(tester);

    expect(calls.map((c) => c.id), contains(2));
    expect(CrashReports.reports.length, reportsBefore);
    pending[2]!.complete();
    await settle(tester);
  });

  testWidgets('Update all ends cleanly with its header scrolled away', (
    tester,
  ) async {
    useView(tester);
    await putSources(tester, [
      installed(1, pending: true),
      installed(2, pending: true),
      for (var i = 3; i < 120; i++) installed(i),
    ]);
    pending[1] = Completer<void>();
    pending[2] = Completer<void>();
    await tester.pumpWidget(harness(ValueNotifier(true)));
    await settle(tester);
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ExtensionScreen)),
    )!;

    await tester.tap(find.text(l10n.update_all));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await settle(tester);
    }
    // The header is dropped once out of the cache.
    expect(find.byType(ShioriSectionHeader, skipOffstage: false), findsNothing);

    pending[1]!.complete();
    pending[2]!.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);

    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 1500));
      await settle(tester);
    }
    // Not busy any more: the action is offered again.
    expect(find.text(l10n.update_all), findsOneWidget);
  });

  testWidgets('an index entry without lang or version still has its row', (
    tester,
  ) async {
    useView(tester);
    await putSources(tester, [
      Source(id: 7, name: 'Bare', itemType: ItemType.manga)
        ..lang = null
        ..version = null,
      installed(8)
        ..lang = null
        ..version = null,
    ]);
    await tester.pumpWidget(harness(ValueNotifier(true)));
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Bare'), findsOneWidget);
    expect(find.text('Source 08'), findsOneWidget);
  });

  testWidgets('a list shorter than the page is pulled to refresh', (
    tester,
  ) async {
    useView(tester);
    await putSources(tester, [installed(1)]);
    await tester.pumpWidget(harness(ValueNotifier(true)));
    await settle(tester);
    expect(calls.where((c) => c.reFresh), isEmpty);

    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 300),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);

    expect(calls.where((c) => c.id == null && c.reFresh), hasLength(1));
  });
}
