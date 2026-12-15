import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/services/trackers/simkl.dart';

/// #922: tracking an anime with Simkl filed it under TV Shows.
///
/// Simkl keeps anime apart from tv, with their own endpoints, and the tracker
/// asked the tv ones for everything that was not manga. Checked against the
/// live API while fixing this: `/search/tv?q=frieren` returns zero rows,
/// `/search/anime?q=frieren` returns "Sousou no Frieren".
///
/// These call the functions the tracker itself uses to build its URLs, so a
/// regression here is a regression there. The requests are not exercised —
/// that needs an account and a token.
void main() {
  group('an anime', () {
    test('goes to the anime endpoints, not the tv ones', () {
      expect(simklMediaType(false), 'anime');
      expect(simklSearchType(false), 'anime');
    });

    test('so its search path and public URL both say anime', () {
      expect('/search/${simklSearchType(false)}', '/search/anime');
      expect(
        'https://simkl.com/${simklSearchType(false)}/12345',
        'https://simkl.com/anime/12345',
      );
    });

    test('and its trending and library lists do too', () {
      expect('/${simklMediaType(false)}/trending', '/anime/trending');
      expect(
        '/sync/all-items/${simklMediaType(false)}',
        '/sync/all-items/anime',
      );
    });
  });

  group('manga', () {
    test('is left exactly where it was', () {
      // Simkl has no manga library; the tracker maps it onto movies, and this
      // fix is not the place to revisit that.
      expect(simklMediaType(true), 'movies');
      expect(simklSearchType(true), 'tv');
    });
  });

  group('an update', () {
    Track track({
      String url = 'https://simkl.com/anime/7',
      int? libraryId,
      TrackStatus status = TrackStatus.watching,
      int read = 2,
    }) => Track(
      mediaId: 7,
      trackingUrl: url,
      libraryId: libraryId,
      status: status,
      lastChapterRead: read,
    );

    test('of a movie added from a shelf is sent as a movie', () {
      // The shelves write simkl.com/movies/<id>, a search simkl.com/movie/<id>.
      for (final url in [
        'https://simkl.com/movies/7',
        'https://simkl.com/movie/7',
      ]) {
        final requests = simklUpdateRequests(track(url: url));
        expect(requests, hasLength(1));
        expect(requests.single.$2.keys, ['movies']);
      }
    });

    test('of an entry already on Simkl sends its status to the list', () {
      final requests = simklUpdateRequests(
        track(libraryId: 1, status: TrackStatus.dropped),
      );

      expect(requests.map((r) => r.$1), ['/sync/history', '/sync/add-to-list']);
      final show = (requests.last.$2['shows'] as List).single as Map;
      expect(show['to'], 'dropped');
      // The history records what was watched, and takes no status.
      final watched = (requests.first.$2['shows'] as List).single as Map;
      expect(watched.containsKey('status'), isFalse);
      expect(watched['episodes'], [
        {'number': 1},
        {'number': 2},
      ]);
    });

    test('of a movie never marks it watched for another status', () {
      final requests = simklUpdateRequests(
        track(
          url: 'https://simkl.com/movies/7',
          libraryId: 1,
          status: TrackStatus.planToWatch,
        ),
      );

      expect(requests.map((r) => r.$1), ['/sync/add-to-list']);
      expect(
        ((requests.single.$2['movies'] as List).single as Map)['to'],
        'plantowatch',
      );
    });

    test('with nothing watched leaves the history alone', () {
      // A show posted there without episodes is recorded as watched in full.
      final requests = simklUpdateRequests(
        track(libraryId: 1, status: TrackStatus.onHold, read: 0),
      );

      expect(requests.map((r) => r.$1), ['/sync/add-to-list']);
    });
  });
}
