import 'dart:async';
import 'dart:io';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/anime/widgets/search_subtitles.dart';
import 'package:mangayomi/services/fetch_subtitles.dart';
import 'package:shiori/shiori.dart';

void main() {
  final series = ImdbTitle(id: 'tt1', primaryTitle: 'Alpha');
  final film = ImdbTitle(id: 'tt2', primaryTitle: 'Beta');
  final pilot = ImdbEpisode(
    id: 'tt1:1:1',
    title: 'Pilot',
    season: '1',
    episode: '1',
  );
  final file = ImdbSubtitle(
    id: 's1',
    url: 'https://example.invalid/s1.srt',
    language: 'eng',
    displayLang: 'English',
    name: 'beta.srt',
    isHearingImpaired: false,
  );

  Future<void> pump(
    WidgetTester tester, {
    required Future<List<ImdbTitle>> Function(String) titles,
    Future<List<ImdbEpisode>?> Function(String)? episodes,
    Future<List<ImdbSubtitle>> Function(String)? subtitles,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.phone,
          ),
          home: Scaffold(
            body: SubtitlesWidgetSearch(
              chapter: Chapter(mangaId: 1, name: 'Episode 1'),
              isLocal: false,
              searchTitles: titles,
              searchEpisodes: episodes ?? (_) async => null,
              searchSubtitles: subtitles ?? (_) async => [],
            ),
          ),
        ),
      ),
    );
    // The first search starts after the first frame.
    await settle(tester);
  }

  testWidgets('Retry runs the step that failed again, not the search', (
    tester,
  ) async {
    var searches = 0;
    var attempts = 0;
    await pump(
      tester,
      titles: (_) async {
        searches++;
        return [series];
      },
      episodes: (_) async {
        if (attempts++ == 0) throw const SocketException('offline');
        return [pilot];
      },
    );
    await tester.tap(find.text('Alpha'));
    await settle(tester);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('No result'), findsNothing);

    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.text('Pilot'), findsOneWidget);
    expect(searches, 1);
  });

  testWidgets('a title loading late does not cover a newer search', (
    tester,
  ) async {
    final slowEpisodes = Completer<List<ImdbEpisode>?>();
    await pump(
      tester,
      titles: (query) async => query == 'beta' ? [film] : [series],
      episodes: (_) => slowEpisodes.future,
    );
    await tester.tap(find.text('Alpha'));
    await settle(tester);

    await tester.enterText(find.byType(TextField), 'beta');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(find.text('Beta'), findsOneWidget);

    slowEpisodes.complete([pilot]);
    await settle(tester);
    expect(find.text('Pilot'), findsNothing);
    expect(find.text('Beta'), findsOneWidget);
  });

  testWidgets('Back from a film\'s subtitles goes to the titles', (
    tester,
  ) async {
    await pump(
      tester,
      titles: (_) async => [film],
      episodes: (_) async => [],
      subtitles: (_) async => [file],
    );
    await tester.tap(find.text('Beta'));
    await settle(tester);
    expect(find.text('beta.srt'), findsOneWidget);

    await tester.tap(find.byTooltip('Back to results'));
    await settle(tester);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('No result'), findsNothing);
  });

  group('saveSubtitleFile', () {
    late Directory directory;
    late File target;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('save_subtitle');
      target = File('${directory.path}/ep_subtitles/eng.srt');
    });

    tearDown(() => directory.deleteSync(recursive: true));

    test('an error answer leaves no file behind', () async {
      expect(
        await saveSubtitleFile(() async => http.Response('gone', 404), target),
        isFalse,
      );
      expect(target.existsSync(), isFalse);
    });

    test('an empty answer leaves no file behind', () async {
      expect(
        await saveSubtitleFile(() async => http.Response('', 200), target),
        isFalse,
      );
      expect(target.existsSync(), isFalse);
    });

    test('a failed request leaves no file behind', () async {
      await expectLater(
        saveSubtitleFile(
          () async => throw const SocketException('offline'),
          target,
        ),
        throwsA(isA<SocketException>()),
      );
      expect(target.existsSync(), isFalse);
    });

    test('a file that came is saved, its folder made', () async {
      const body = '1\n00:00:01,000 --> 00:00:02,000\nHello\n';
      expect(
        await saveSubtitleFile(() async => http.Response(body, 200), target),
        isTrue,
      );
      expect(target.readAsStringSync(), body);
    });
  });
}

/// Lets the lookups answer and the sheet's size animation end; the loading
/// spinner never settles, so pumpAndSettle cannot be used.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}
