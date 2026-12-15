// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:typed_data';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/anime/widgets/anime_screenshot_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shiori/shiori.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// A player whose screenshot is [frame]: null when mpv has no frame yet.
class _FakePlayer extends Fake implements Player {
  _FakePlayer(this.frame);
  final Uint8List? frame;

  @override
  Future<Uint8List?> screenshot({
    String? format = 'image/jpeg',
    bool includeLibassSubtitles = false,
  }) async => frame;
}

Chapter _episode() =>
    Chapter(id: 1, mangaId: 1, name: 'Episode 1')
      ..manga.value = Manga(
        source: 'src',
        author: '',
        artist: '',
        genre: const [],
        imageUrl: '',
        lang: 'en',
        link: '/series',
        name: 'Series',
        status: Status.unknown,
        description: '',
        sourceId: 1,
        itemType: ItemType.anime,
      );

void main() {
  late Directory documents;
  late BuildContext hostContext;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('screenshot_sheet');
    PathProviderPlatform.instance = _Paths(documents.path);
  });
  tearDown(() => documents.deleteSync(recursive: true));

  Widget host() => MaterialApp(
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
        return const Scaffold(body: SizedBox.expand());
      },
    ),
  );

  Future<void> openSheet(WidgetTester tester, Uint8List? frame) async {
    await tester.pumpWidget(host());
    showAnimeShareScreenshotActions(
      hostContext,
      player: _FakePlayer(frame),
      episode: _episode(),
      currentPosition: const Duration(minutes: 1),
      includeSubtitles: () => false,
      onIncludeSubtitlesChanged: (_) {},
    );
    await tester.pumpAndSettle();
  }

  /// Taps [action] in the sheet and lets its file work run for real.
  Future<void> tapAction(WidgetTester tester, String action) async {
    await tester.tap(find.text(action));
    // Each step of the real file work resumes only on a pump.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> dismissToasts(WidgetTester tester) async {
    BotToast.cleanAll();
    await tester.pumpAndSettle();
  }

  testWidgets('no frame yet: Save says so instead of throwing', (tester) async {
    await openSheet(tester, null);
    await tapAction(tester, 'Save');

    expect(tester.takeException(), isNull);
    expect(find.text("Couldn't take a screenshot of this frame"), findsOne);
    expect(find.text('Picture saved'), findsNothing);
    await dismissToasts(tester);
  });

  testWidgets('no frame yet: Set as cover says so and asks nothing', (
    tester,
  ) async {
    await openSheet(tester, null);
    await tapAction(tester, 'Set as cover');

    expect(tester.takeException(), isNull);
    expect(find.text("Couldn't take a screenshot of this frame"), findsOne);
    expect(find.text('Use this as cover art?'), findsNothing);
    await dismissToasts(tester);
  });

  testWidgets('no frame yet: Share says so instead of throwing', (
    tester,
  ) async {
    await openSheet(tester, null);
    await tapAction(tester, 'Share');

    expect(tester.takeException(), isNull);
    expect(find.text("Couldn't take a screenshot of this frame"), findsOne);
    await dismissToasts(tester);
  });

  testWidgets('a gallery that cannot be written says so', (tester) async {
    // A file where the gallery folder should be: the folder cannot be made
    // and the write fails, as without the storage permission.
    final mangayomi = Directory(p.join(documents.path, 'Mangayomi'))
      ..createSync();
    File(p.join(mangayomi.path, 'Pictures')).writeAsStringSync('');

    await openSheet(tester, Uint8List.fromList([1, 2, 3]));
    await tapAction(tester, 'Save');

    expect(tester.takeException(), isNull);
    expect(find.text("Couldn't save the picture"), findsOne);
    expect(find.text('Picture saved'), findsNothing);
    await dismissToasts(tester);
  });

  testWidgets('a frame is saved to the gallery', (tester) async {
    await openSheet(tester, Uint8List.fromList([1, 2, 3]));
    await tapAction(tester, 'Save');

    expect(find.text('Picture saved'), findsOne);
    final saved = Directory(p.join(documents.path, 'Mangayomi', 'Pictures'))
        .listSync()
        .whereType<File>()
        .single;
    expect(saved.readAsBytesSync(), [1, 2, 3]);
    await dismissToasts(tester);
  });
}
