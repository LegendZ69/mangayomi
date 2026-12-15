import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/repositories/track_repository.dart';

Track _track(TrackerProviders tracker, int? mediaId, {ItemType? itemType}) =>
    Track(
      status: TrackStatus.watching,
      syncId: tracker.syncId,
      mediaId: mediaId,
      mangaId: 1,
      itemType: itemType ?? ItemType.anime,
    );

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
    directory = Directory.systemTemp.createTempSync('track_repository');
    isar = await Isar.open(
      [TrackSchema],
      directory: directory.path,
      name: 'track_repository_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<void> put(List<Track> tracks) =>
      isar.writeTxn(() => isar.tracks.putAll(tracks));

  group('watchByEitherMediaId', () {
    test('matches a MyAnimeList or AniList entry by its own id', () async {
      await put([
        _track(TrackerProviders.myAnimeList, 21),
        _track(TrackerProviders.anilist, 30),
      ]);

      final mal = await trackRepository.watchByEitherMediaId(21, null).first;
      expect(mal.map((t) => t.syncId), [TrackerProviders.myAnimeList.syncId]);
      final al = await trackRepository.watchByEitherMediaId(99, 30).first;
      expect(al.map((t) => t.syncId), [TrackerProviders.anilist.syncId]);
    });

    // The Sequels list put its in-library veil on unrelated entries.
    test('ignores the same number on another tracker', () async {
      await put([
        // The local tracker stores the series' database id.
        _track(TrackerProviders.local, 21),
        _track(TrackerProviders.kitsu, 21),
        _track(TrackerProviders.anilist, 21),
        // A manga's MyAnimeList id is not an anime's.
        _track(TrackerProviders.myAnimeList, 30, itemType: ItemType.manga),
      ]);

      expect(await trackRepository.watchByEitherMediaId(21, null).first, []);
      expect(await trackRepository.watchByEitherMediaId(30, null).first, []);
    });

    test('a missing id matches no track without a media id', () async {
      await put([
        _track(TrackerProviders.myAnimeList, null),
        _track(TrackerProviders.anilist, null),
      ]);

      expect(await trackRepository.watchByEitherMediaId(21, null).first, []);
      expect(await trackRepository.watchByEitherMediaId(null, null).first, []);
    });
  });
}
