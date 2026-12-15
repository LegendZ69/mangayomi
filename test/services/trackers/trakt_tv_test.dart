import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/oauth.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/services/trackers/trakt_tv.dart';

/// A request Trakt was sent.
typedef _Sent = ({String method, String path, Object? body});

/// Trakt, as far as these tests ask it: [answer] gives the reply to a
/// request, or throws for one that never got through.
class _FakeTraktTv extends TraktTv {
  _FakeTraktTv(List<_Sent> sent, Response Function(_Sent request) answer)
    : _client = InterceptedClient.build(
        client: MockClient((request) async {
          final asked = (
            method: request.method,
            path: request.url.path,
            body: request.body.isEmpty ? null : jsonDecode(request.body),
          );
          sent.add(asked);
          return answer(asked);
        }),
        interceptors: [],
      );

  final InterceptedClient _client;

  @override
  InterceptedClient get http => _client;
}

/// The stored account, kept in memory.
class _Stored {
  _Stored(this.account);
  TrackPreference? account;
}

class _FakeTracks extends Tracks {
  _FakeTracks(this.stored);

  final _Stored stored;

  @override
  TrackPreference? build({required int? syncId}) => stored.account;

  @override
  void setRefreshing(bool refreshing) =>
      state = stored.account?..refreshing = refreshing;

  @override
  void login(TrackPreference trackPreference) =>
      state = stored.account = trackPreference;

  @override
  void logout() => state = stored.account = null;
}

final _syncId = TrackerProviders.trakt.syncId;

String _token({required bool expired}) => jsonEncode(
  OAuth(
    accessToken: 'access',
    refreshToken: 'old-refresh',
    expiresIn: DateTime.now()
        .add(Duration(days: expired ? -1 : 1))
        .millisecondsSinceEpoch,
  ).toJson(),
);

Response _json(Object? body, [int status = 200]) =>
    Response(jsonEncode(body), status);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<_Sent> sent;
  late _Stored stored;
  late ProviderContainer container;

  TraktTv trakt(
    Response Function(_Sent request) answer, {
    bool expired = false,
  }) {
    sent = [];
    stored = _Stored(
      TrackPreference(
        syncId: _syncId,
        username: 'viewer',
        oAuth: _token(expired: expired),
      ),
    );
    container = ProviderContainer(
      overrides: [
        tracksProvider.overrideWith2((_) => _FakeTracks(stored)),
        traktTvProvider.overrideWith2((_) => _FakeTraktTv(sent, answer)),
      ],
    );
    addTearDown(container.dispose);
    return container.read(
      traktTvProvider(
        syncId: _syncId,
        itemType: ItemType.anime,
        widgetRef: container,
      ).notifier,
    );
  }

  Track show({int watched = 3, int? score}) => Track(
    syncId: _syncId,
    mediaId: 7,
    status: TrackStatus.watching,
    lastChapterRead: watched,
    totalChapter: 5,
    score: score,
    trackingUrl: 'https://trakt.tv/shows/series',
  );

  Track movie({int? score}) => Track(
    syncId: _syncId,
    mediaId: 9,
    status: TrackStatus.completed,
    lastChapterRead: 1,
    totalChapter: 1,
    score: score,
    trackingUrl: 'https://trakt.tv/movies/film',
  );

  /// A five-episode show, of which Trakt has [watched] as watched.
  Response Function(_Sent) showAnswers(
    Set<int> watched, {
    Response Function(_Sent)? writes,
  }) =>
      (request) => switch (request.path) {
        '/shows/7/seasons' => _json([
          {'number': 0, 'episodes': List.filled(2, {})},
          {'number': 1, 'episodes': List.filled(5, {})},
        ]),
        '/shows/7/progress/watched' => _json({
          'seasons': [
            {
              'number': 1,
              'episodes': [
                for (var i = 1; i <= 5; i++)
                  {'number': i, 'completed': watched.contains(i)},
              ],
            },
          ],
        }),
        _ => writes?.call(request) ?? _json({}, 201),
      };

  List<int> episodesPosted() => [
    for (final request in sent)
      if (request.path == '/sync/history')
        for (final season
            in ((request.body as Map)['shows'] as List).single['seasons']
                as List)
          for (final episode in season['episodes'] as List)
            episode['number'] as int,
  ];

  // Trakt's history is a list of plays: every episode posted again was one
  // more play of it, on each episode watched.
  test('a show is sent only the episodes Trakt does not have', () async {
    final tracker = trakt(showAnswers({1, 2}));
    await tracker.update(show(watched: 3), false);

    expect(episodesPosted(), [3]);
  });

  test('nothing new, nothing posted to the history', () async {
    final tracker = trakt(showAnswers({1, 2, 3}));
    await tracker.update(show(watched: 3), false);

    expect([for (final r in sent) r.path], isNot(contains('/sync/history')));
  });

  test('a watched movie is not watched again when its score changes', () async {
    final tracker = trakt(
      (request) => request.path == '/sync/history/movies/9'
          ? _json([
              {'id': 1, 'type': 'movie'},
            ])
          : _json({}, 201),
    );
    await tracker.update(movie(score: 8), true);

    expect(
      [
        for (final r in sent)
          if (r.method == 'POST') r.path,
      ],
      ['/sync/ratings'],
    );
  });

  test('a movie not watched yet is posted', () async {
    final tracker = trakt(
      (request) =>
          request.path == '/sync/history/movies/9' ? _json([]) : _json({}, 201),
    );
    await tracker.update(movie(), true);

    expect(
      [
        for (final r in sent)
          if (r.method == 'POST') r.path,
      ],
      ['/sync/history'],
    );
  });

  // Trakt takes one write a second: the rating right after the history was
  // refused, and the score shown was one Trakt never got.
  test('a write refused for the rate limit is sent again once', () async {
    var refused = 0;
    final tracker = trakt(
      showAnswers(
        {1, 2},
        writes: (request) => request.path == '/sync/ratings' && refused++ == 0
            ? Response('', 429, headers: {'retry-after': '0'})
            : _json({}, 201),
      ),
    );
    await tracker.update(show(score: 8), false);

    expect([
      for (final r in sent)
        if (r.path == '/sync/ratings') r.body,
    ], hasLength(2));
  });

  test('a write Trakt refuses is an error, not a sync', () async {
    final revoked = trakt(
      showAnswers({}, writes: (_) => _json({'error': 'invalid_grant'}, 401)),
    );
    await expectLater(revoked.update(show(), false), throwsException);

    final limited = trakt(
      showAnswers(
        {},
        writes: (request) => request.path == '/sync/ratings'
            ? Response('', 429, headers: {'retry-after': '0'})
            : _json({}, 201),
      ),
    );
    await expectLater(limited.update(show(score: 8), false), throwsException);
  });

  // The refresh spends the old refresh token: the new one is all that is
  // left, and a failed name lookup lost it.
  test('a refreshed token is kept when the name lookup fails', () async {
    final tracker = trakt((request) {
      if (request.path == '/oauth/token') {
        return _json({
          'access_token': 'new-access',
          'refresh_token': 'new-refresh',
          'expires_in': 86400,
          'token_type': 'bearer',
        });
      }
      throw const SocketException('offline');
    }, expired: true);

    expect(await tracker.checkRefresh(), isTrue);

    final oAuth = OAuth.fromJson(
      jsonDecode(stored.account!.oAuth!) as Map<String, dynamic>,
    );
    expect(oAuth.refreshToken, 'new-refresh');
    expect(stored.account!.username, 'viewer');
    expect(stored.account!.refreshing, isFalse);
  });
}
