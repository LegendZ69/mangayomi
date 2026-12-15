import 'dart:async';
import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/modules/anime/anime_player_view.dart';
import 'package:mangayomi/modules/anime/providers/anime_player_controller_provider.dart';
import 'package:mangayomi/modules/reader_common/reader_chapter_navigation.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/modules/widgets/progress_center.dart';
import 'package:mangayomi/services/get_video_list.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

typedef _VideoList = (List<Video>, bool, List<String>, Directory?);

/// The player's states before a video plays: loading, failure and no video.
/// None of them builds the native player, so they run here.
void main() {
  late Directory directory;
  late int episodeId;

  /// The fullscreen calls the window was sent, in order.
  final fullScreenCalls = <bool>[];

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
    directory = Directory.systemTemp.createTempSync('anime_player_states');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema, SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'anime_player_states_${directory.path.hashCode}',
    );
    // A torrent the user added: a local series whose videos the torrent
    // names, possibly none.
    final manga = Manga(
      source: 'torrent',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: '',
      link: '',
      name: 'Series',
      status: Status.unknown,
      description: '',
      sourceId: null,
      itemType: ItemType.anime,
      isLocalArchive: true,
    );
    final episode = Chapter(mangaId: null, name: 'Episode 1', isRead: false);
    isar.writeTxnSync(() {
      isar.settings.putSync(Settings());
      isar.mangas.putSync(manga);
      episode
        ..mangaId = manga.id
        ..manga.value = manga;
      isar.chapters.putSync(episode);
      episode.manga.saveSync();
    });
    episodeId = episode.id!;

    fullScreenCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          if (call.method == 'setFullScreen') {
            fullScreenCalls.add(
              (call.arguments as Map)['isFullScreen'] as bool,
            );
          }
          return null;
        });
    ReaderChapterNavigation.reset();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    ReaderChapterNavigation.reset();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// Opens the player on the episode from a page under it, [videoList]
  /// answering each request for the episode's videos.
  Future<ProviderContainer> open(
    WidgetTester tester,
    FutureOr<_VideoList> Function() videoList,
  ) async {
    final container = ProviderContainer(
      // A failure is the answer here, not something to wait out.
      retry: (retryCount, error) => null,
      overrides: [
        getVideoListProvider.overrideWith((ref, episode) => videoList()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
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
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AnimePlayerView(episodeId: episodeId),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return container;
  }

  Future<void> goBack(WidgetTester tester) async {
    await tester.tap(find.byType(BackButtonIcon));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a torrent that names no video says so', (tester) async {
    await open(tester, () => (<Video>[], false, <String>[], null));

    expect(find.byType(ErrorState), findsOneWidget);
    expect(find.text('Video list is empty'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('retrying an empty list shows that it is loading', (
    tester,
  ) async {
    var requests = 0;
    final secondAnswer = Completer<_VideoList>();
    await open(tester, () {
      requests++;
      return requests == 1
          ? (<Video>[], false, <String>[], null)
          : secondAnswer.future;
    });
    expect(find.byType(ErrorState), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();

    expect(requests, 2);
    expect(find.byType(ProgressCenter), findsOneWidget);
    expect(find.byType(ErrorState), findsNothing);

    // Still none: the message is back.
    secondAnswer.complete((<Video>[], false, <String>[], null));
    await tester.pump();
    await tester.pump();
    expect(find.byType(ErrorState), findsOneWidget);
  });

  testWidgets(
    'back from a next episode that failed leaves the fullscreen it kept',
    (tester) async {
      final container = await open(
        tester,
        () => throw Exception('source is down'),
      );
      expect(find.byType(ErrorState), findsOneWidget);
      // As after an episode change in fullscreen: the window still is, and
      // only the player that never came up would have told this state.
      container.read(fullscreenProvider.notifier).state = true;

      await goBack(tester);

      expect(find.byType(AnimePlayerView), findsNothing);
      expect(fullScreenCalls, [false]);
      expect(container.read(fullscreenProvider), isFalse);
    },
    skip: !isDesktop,
  );

  testWidgets('back in a window sends the window nothing', (tester) async {
    await open(tester, () => throw Exception('source is down'));

    await goBack(tester);

    expect(find.byType(AnimePlayerView), findsNothing);
    expect(fullScreenCalls, isEmpty);
  });

  testWidgets(
    'the flag of an episode picked in the list is not left for a reader',
    (tester) async {
      await open(tester, () => throw Exception('source is down'));
      expect(find.byType(ErrorState), findsOneWidget);
      // What the episode list sets before it replaces the player.
      ReaderChapterNavigation.markNavigatingToChapter();

      await goBack(tester);

      expect(find.byType(AnimePlayerView), findsNothing);
      expect(ReaderChapterNavigation.isNavigatingToChapter, isFalse);
    },
  );
}
