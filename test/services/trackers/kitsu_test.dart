import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/services/trackers/kitsu.dart';

/// Kitsu answers with JSON:API documents: a library entry in `data`, the
/// manga or anime it points at in `included`. The entry's id is its library
/// id, not the media's, and reading it as the media's sent "Open in browser"
/// to an unrelated title.
void main() {
  late ProviderContainer container;
  late Kitsu kitsu;

  setUp(() {
    container = ProviderContainer();
    kitsu = container.read(
      kitsuProvider(syncId: 3, widgetRef: container).notifier,
    );
  });

  tearDown(() => container.dispose());

  Map<String, dynamic> entry(String id, String mediaId, {int progress = 0}) => {
    'id': id,
    'type': 'libraryEntries',
    'attributes': {
      'status': 'current',
      'progress': progress,
      'ratingTwenty': null,
      'startedAt': null,
      'finishedAt': null,
    },
    'relationships': {
      'manga': {
        'data': {'type': 'manga', 'id': mediaId},
      },
    },
  };

  Map<String, dynamic> manga(String id, String title) => {
    'id': id,
    'type': 'manga',
    'attributes': {'canonicalTitle': title, 'chapterCount': 12},
  };

  test('a found entry keeps the media id apart from the library id', () {
    final track = Track(syncId: 3, mediaId: 42, status: TrackStatus.reading);
    final parsed = kitsu.parseTrackResponse(
      Response(
        jsonEncode({
          'data': [entry('5000000', '42', progress: 4)],
          'included': [manga('42', 'Series')],
        }),
        200,
      ),
      track,
      'manga',
    )!;

    expect(parsed.mediaId, 42);
    expect(parsed.libraryId, 5000000);
    expect(parsed.trackingUrl, 'https://kitsu.app/manga/42');
    expect(parsed.title, 'Series');
    expect(parsed.lastChapterRead, 4);
  });

  test('a track stored with the entry id as its media id is healed', () {
    // What an earlier version wrote: both ids set to the entry's.
    final track = Track(
      syncId: 3,
      mediaId: 5000000,
      libraryId: 5000000,
      status: TrackStatus.reading,
    );
    final parsed = kitsu.parseTrackResponse(
      Response(
        jsonEncode({
          'data': [entry('5000000', '42')],
          'included': [manga('42', 'Series')],
        }),
        200,
      ),
      track,
      'manga',
    )!;

    expect(parsed.mediaId, 42);
    expect(parsed.trackingUrl, 'https://kitsu.app/manga/42');
  });

  group('the library shelf', () {
    test('pairs each entry with its own media, whatever the order', () {
      final items = kitsu.userDataFromResponse({
        'data': [entry('900', '1'), entry('901', '2')],
        'included': [manga('2', 'Second'), manga('1', 'First')],
      }, 'manga');

      expect(items.map((i) => i.title), ['First', 'Second']);
      expect(items.map((i) => i.mediaId), [1, 2]);
      expect(items.map((i) => i.libraryId), [900, 901]);
      expect(items.first.trackingUrl, 'https://kitsu.app/manga/1');
    });

    test('is empty, not an error, when nothing is included', () {
      expect(kitsu.userDataFromResponse({'data': []}, 'manga'), isEmpty);
    });
  });
}
