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
import 'package:mangayomi/modules/browse/extension/extension_detail.dart';
import 'package:mangayomi/modules/browse/extension/widgets/create_extension.dart';
import 'package:mangayomi/modules/more/settings/browse/providers/browse_state_provider.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/source_code_errors.dart';
import 'package:shiori/shiori.dart';

class _Developer extends DeveloperModeState {
  @override
  bool build() => true;
}

void main() {
  late Directory dir;
  late Isar db;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    dir = await Directory.systemTemp.createTemp('mangayomi-ext-detail-');
    db = await StorageProvider().initDB(dir.path);
    app.isar = db;
  });

  tearDownAll(() async {
    await db.close(deleteFromDisk: true);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  setUp(() {
    db.writeTxnSync(() => db.sources.clearSync());
    SourceCodeErrors.notifier.value = const {};
  });

  Source local({String code = 'OLD'}) => Source(
    id: 1,
    name: 'Local',
    lang: 'en',
    baseUrl: 'https://old.test',
    iconUrl: 'https://old.test/icon.png',
    isAdded: true,
    isLocal: true,
    sourceCode: code,
    itemType: ItemType.manga,
  );

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [developerModeStateProvider.overrideWith(_Developer.new)],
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
          home: page,
        ),
      ),
    );
    await tester.pump();
  }

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(Scaffold).first))!;

  testWidgets('opens on a source whose row is gone', (tester) async {
    // An uninstalled local extension: its row is deleted while the source
    // screen that opens this page still shows it.
    await pump(
      tester,
      ExtensionDetail(
        source: Source(id: 999, name: 'Gone', lang: 'en'),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Gone'), findsOneWidget);
  });

  testWidgets('offers the code only when it is text', (tester) async {
    db.writeTxnSync(
      () => db.sources.putSync(
        Source(
          id: 2,
          name: 'Package',
          lang: 'en',
          isAdded: true,
          sourceCode: 'UEsDBA==',
          itemType: ItemType.manga,
        )..sourceCodeLanguage = SourceCodeLanguage.aidoku,
      ),
    );
    await pump(tester, ExtensionDetail(source: Source(id: 2)));
    // Neither the row nor the error banner's button.
    expect(find.text(l10nOf(tester).edit_code), findsNothing);

    db.writeTxnSync(() => db.sources.putSync(local()));
    await pump(
      tester,
      ExtensionDetail(key: const ValueKey(1), source: local()),
    );
    // The row, and the error banner's button: the code does not parse.
    expect(find.text(l10nOf(tester).edit_code), findsWidgets);
  });

  testWidgets('Edit metadata keeps the code saved since the page opened', (
    tester,
  ) async {
    db.writeTxnSync(() => db.sources.putSync(local()));
    // The copy the page was opened with, then the editor saving new code.
    final stale = db.sources.getSync(1)!;
    db.writeTxnSync(() => db.sources.putSync(local(code: 'NEW')));

    await pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CreateExtension(editSource: stale),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final l10n = l10nOf(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, l10n.base_url),
      'https://new.test',
    );
    await tester.tap(find.text(l10n.save));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final row = db.sources.getSync(1)!;
    expect(row.baseUrl, 'https://new.test');
    expect(row.sourceCode, 'NEW');
    await tester.pump(const Duration(seconds: 10));
  });
}
