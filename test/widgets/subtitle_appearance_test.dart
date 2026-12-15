import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/anime/providers/state_provider.dart';
import 'package:mangayomi/modules/anime/widgets/subtitle_setting_widget.dart';
import 'package:shiori/shiori.dart';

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
    directory = Directory.systemTemp.createTempSync('subtitle_appearance');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'subtitle_appearance_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()));
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: SubtitleAppearanceWidget(hasSubtitleTrack: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  PlayerSubtitleSettings stored() =>
      isar.settings.getSync(227)!.playerSubtitleSettings!;

  // First in the file: the settings writes go through one global queue that
  // chains each write on the last, and a write queued in an earlier test
  // waits on that test's fake clock, which never runs again.
  testWidgets('a colour slider is written once, when let go of', (
    tester,
  ) async {
    await pump(tester);
    final before = stored().textColorR;

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(Slider).first),
    );
    await tester.pump();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(stored().textColorR, before, reason: 'nothing written mid-drag');

    await gesture.up();
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SubtitleAppearanceWidget)),
    );
    final shown = container.read(subtitleSettingsStateProvider).textColorR;
    expect(shown, isNot(before));
    expect(stored().textColorR, shown);
  });

  testWidgets('a font size typed is applied when the field is left', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '60');
    await tester.pump();
    // No submit, as on the iPhone's number pad: a touch elsewhere.
    await tester.tap(find.text('Style'));
    await tester.pump();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SubtitleAppearanceWidget)),
    );
    expect(container.read(subtitleSettingsStateProvider).fontSize, 60);
    expect(find.widgetWithText(TextField, '60'), findsOneWidget);
  });

  testWidgets('a font size that is no number is put back when left', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.pump();
    await tester.tap(find.text('Style'));
    await tester.pump();
    expect(find.widgetWithText(TextField, '45'), findsOneWidget);
  });
}
