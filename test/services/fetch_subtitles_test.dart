import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/services/fetch_subtitles.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('fetchImdbTitles', () {
    test('reads series and films, the best match of each first', () async {
      final client = MockClient((request) async {
        final series = request.url.path.contains('/catalog/series/');
        return _json({
          'metas': series
              ? [
                  {
                    'id': 'tt0903747',
                    'type': 'series',
                    'name': 'Breaking Bad',
                    'releaseInfo': '2008–2013',
                    'poster': 'https://images.example/tt0903747',
                  },
                  {
                    'id': 'tt2387761',
                    'type': 'series',
                    'name': 'Breaking Bad: Original Minisodes',
                    'releaseInfo': '2009–',
                  },
                ]
              : [
                  {
                    'id': 'tt9243946',
                    'type': 'movie',
                    'name': 'El Camino: A Breaking Bad Movie',
                    'releaseInfo': '2019',
                  },
                ],
        });
      });

      final titles = await fetchImdbTitles('breaking bad', client: client);

      expect(titles.map((t) => t.id), ['tt0903747', 'tt9243946', 'tt2387761']);
      expect(titles[0].primaryTitle, 'Breaking Bad');
      expect(titles[0].type, 'series');
      expect(titles[0].primaryImage, 'https://images.example/tt0903747');
      expect((titles[0].startYear, titles[0].endYear), (2008, 2013));
      expect((titles[1].startYear, titles[1].endYear), (2019, null));
      expect((titles[2].startYear, titles[2].endYear), (2009, null));
      expect(titles[2].primaryImage, isNull);
    });

    test('sends the whole term, whatever characters it holds', () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        return _json({'metas': []});
      });

      await fetchImdbTitles(' Tom & Jerry #2? ', client: client);

      expect(requests, hasLength(2));
      for (final url in requests) {
        expect(url.host, 'v3-cinemeta.strem.io');
        expect(url.hasQuery, isFalse);
        expect(url.hasFragment, isFalse);
        expect(url.pathSegments.last, 'search=Tom & Jerry #2?.json');
      }
    });

    test('a failed lookup is an error, not an empty result', () async {
      await expectLater(
        fetchImdbTitles(
          'one piece',
          client: MockClient((_) async => http.Response('down', 503)),
        ),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        fetchImdbTitles(
          'one piece',
          client: MockClient((_) async => throw const SocketException('dns')),
        ),
        throwsA(isA<SocketException>()),
      );
    });

    test('asks nothing for an empty term', () async {
      final client = MockClient((_) async => fail('no request expected'));

      expect(await fetchImdbTitles('  ', client: client), isEmpty);
    });
  });

  group('fetchImdbEpisodes', () {
    test('lists the episodes in order, specials last', () async {
      late Uri asked;
      final client = MockClient((request) async {
        asked = request.url;
        return _json({
          'meta': {
            'id': 'tt0903747',
            'videos': [
              {
                'id': 'tt0903747:0:1',
                'name': 'Special',
                'season': 0,
                'episode': 1,
              },
              {
                'id': 'tt0903747:1:2',
                'name': "Cat's in the Bag...",
                'season': 1,
                'number': 2,
                'episode': 2,
              },
              {
                'id': 'tt0903747:1:1',
                'name': 'Pilot',
                'season': 1,
                'episode': 1,
                'thumbnail': 'https://episodes.example/1/1.jpg',
              },
              {
                'id': 'tt0903747:2:1',
                'title': 'Seven Thirty-Seven',
                'season': 2,
                'number': 1,
              },
            ],
          },
        });
      });

      final episodes = (await fetchImdbEpisodes('tt0903747', client: client))!;

      expect(asked.path, '/meta/series/tt0903747.json');
      expect(episodes.map((e) => e.id), [
        'tt0903747:1:1',
        'tt0903747:1:2',
        'tt0903747:2:1',
        'tt0903747:0:1',
      ]);
      expect(episodes[0].title, 'Pilot');
      expect((episodes[0].season, episodes[0].episode), ('1', '1'));
      expect(episodes[0].primaryImage, 'https://episodes.example/1/1.jpg');
      expect(episodes[2].title, 'Seven Thirty-Seven');
      expect(episodes[2].episode, '1');
    });

    test('a film has no episodes', () async {
      // Null, not an empty list: the sheet would show that as a level of
      // its own, "No result", on the way back from the film's subtitles.
      expect(
        await fetchImdbEpisodes(
          'tt0133093',
          client: MockClient((_) async => _json({})),
        ),
        isNull,
      );
      expect(
        await fetchImdbEpisodes(
          'tt0133093',
          client: MockClient((_) async => http.Response('Not found', 404)),
        ),
        isNull,
      );
    });

    test('a failed lookup is an error', () async {
      await expectLater(
        fetchImdbEpisodes(
          'tt0903747',
          client: MockClient((_) async => http.Response('down', 500)),
        ),
        throwsA(isA<HttpException>()),
      );
    });
  });

  group('fetchImdbSubtitles', () {
    final subtitles = {
      'subtitles': [
        {
          'id': '4290498',
          'url': 'https://subs.example/file/1952100886',
          'SubEncoding': 'CP1252',
          'lang': 'pob',
          'subtitleFileName': 'Breaking.Bad.S01E01.DVDRip.XviD-ORPHEUS.srt',
          'season': 1,
          'episode': 1,
        },
        {'id': 37756, 'url': 'https://subs.example/file/45899', 'lang': 'xyz'},
        // Nothing to load: left out.
        {'id': '1', 'lang': 'eng'},
      ],
      'cacheMaxAge': 600,
    };

    test('asks for an episode by its series id, season and number', () async {
      late Uri asked;
      final client = MockClient((request) async {
        asked = request.url;
        return _json(subtitles);
      });

      final found = await fetchImdbSubtitles('tt0903747:1:1', client: client);

      expect(asked.host, 'opensubtitles-v3.strem.io');
      expect(
        Uri.decodeComponent(asked.path),
        '/subtitles/series/tt0903747:1:1.json',
      );
      expect(found, hasLength(2));
      expect(found[0].id, '4290498');
      expect(found[0].url, 'https://subs.example/file/1952100886');
      expect(found[0].language, 'pob');
      expect(found[0].displayLang, 'Portuguese (Brazil)');
      expect(found[0].format, 'srt');
      expect(found[0].name, 'Breaking.Bad.S01E01.DVDRip.XviD-ORPHEUS.srt');
      expect(found[1].id, '37756');
      expect(found[1].displayLang, 'XYZ');
      expect(found[1].name, isNull);
    });

    test('asks for a film by its id alone', () async {
      late Uri asked;
      final client = MockClient((request) async {
        asked = request.url;
        return _json({'subtitles': []});
      });

      expect(await fetchImdbSubtitles('tt0133093', client: client), isEmpty);
      expect(asked.path, '/subtitles/movie/tt0133093.json');
    });

    test('an error object answered with status 200 is an error', () async {
      // What the previous service answers every search with today; it used
      // to be read as "no subtitles".
      final client = MockClient(
        (_) async => _json({'code': 403, 'message': 'Invalid API key'}),
      );

      await expectLater(
        fetchImdbSubtitles('tt0133093', client: client),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Invalid API key'),
          ),
        ),
      );
    });

    test('an answer that is not an object is an error', () async {
      await expectLater(
        fetchImdbSubtitles(
          'tt0133093',
          client: MockClient((_) async => _json(['nope'])),
        ),
        throwsFormatException,
      );
    });
  });
}
