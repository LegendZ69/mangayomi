import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_search.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/trackers/anilist.dart';
import 'package:mangayomi/services/trackers/base_tracker.dart';
import 'package:mangayomi/services/trackers/kitsu.dart';
import 'package:mangayomi/services/trackers/local_tracker.dart';
import 'package:mangayomi/services/trackers/myanimelist.dart';
import 'package:mangayomi/services/trackers/simkl.dart';
import 'package:mangayomi/services/trackers/trakt_tv.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'track_state_providers.g.dart';

/// Sends what was read or watched to the trackers, on a Ref that lives as
/// long as the app. A tracker answers over the network, by when the reader or
/// player that asked may have closed: its Ref, which the answer used to be
/// written through, was gone by then (#1079).
@Riverpod(keepAlive: true)
class TrackerSync extends _$TrackerSync {
  @override
  void build() {}

  /// This Ref, for the tracker calls started from a screen: they outlive it
  /// the same way.
  Ref get appRef => ref;

  /// Sends [track] and writes the answer back, throwing what the tracker
  /// throws: for a caller that waits and puts its edit back on a failure.
  Future<void> send(Track track, ItemType itemType) =>
      trackState(track, itemType).updateManga();

  Future<void> update(Track track, ItemType itemType) async {
    try {
      await send(track, itemType);
    } catch (e, stack) {
      // Nobody awaits this, the reader or player that sent it is closing:
      // said here, or progress that did not reach the tracker would only be
      // a crash report.
      toastError(e, stack: stack, source: 'tracker sync');
    }
  }

  /// [TrackState] answered through this Ref, for a match or a new entry
  /// started from a sheet that may be closed before the tracker answers.
  TrackState trackState(Track? track, ItemType itemType) => ref.read(
    trackStateProvider(
      track: track,
      itemType: itemType,
      widgetRef: ref,
    ).notifier,
  );
}

/// Whether an [itemType] entry goes to the manga side of tracker [syncId]
/// rather than its anime side. MyAnimeList, AniList and Kitsu keep light
/// novels with manga, and the local tracker reads a novel as a book; Simkl
/// and Trakt have no such side, so a novel stays where it was there.
///
/// A novel [linked] before that was searched for, and linked, on the anime
/// side, which its link or its watch status still says: it stays there, as
/// on the manga side its id is another title.
bool tracksAsManga(ItemType? itemType, int? syncId, {Track? linked}) {
  if (itemType != ItemType.novel) return itemType == ItemType.manga;
  if (syncId == TrackerProviders.simkl.syncId ||
      syncId == TrackerProviders.trakt.syncId) {
    return false;
  }
  // The local tracker has no sides: a novel's "watching" there only came
  // from the reader's old check, and is put right.
  if (linked == null || syncId == TrackerProviders.local.syncId) return true;
  return !(linked.trackingUrl?.contains('/anime/') ?? false) &&
      !const {
        TrackStatus.watching,
        TrackStatus.planToWatch,
        TrackStatus.reWatching,
      }.contains(linked.status);
}

@riverpod
class TrackState extends _$TrackState {
  @override
  Track build({
    Track? track,
    required ItemType? itemType,
    required dynamic widgetRef,
  }) {
    _appRef = ref.read(trackerSyncProvider.notifier).appRef;
    return track!;
  }

  /// Used in place of [widgetRef], which is a screen's: a tracker answers
  /// over the network, by when the sheet, search or library that asked may
  /// be closed, and its WidgetRef with it (#1079). Taken here, while both
  /// are still there.
  late Ref _appRef;

  BaseTracker getNotifier(int syncId) {
    return switch (syncId) {
      1 => _appRef.read(
        myAnimeListProvider(
          syncId: syncId,
          itemType: itemType,
          widgetRef: _appRef,
        ).notifier,
      ),
      2 => _appRef.read(
        anilistProvider(
          syncId: syncId,
          itemType: itemType,
          widgetRef: _appRef,
        ).notifier,
      ),
      3 => _appRef.read(
        kitsuProvider(
          syncId: syncId,
          itemType: itemType,
          widgetRef: _appRef,
        ).notifier,
      ),
      4 => _appRef.read(
        simklProvider(
          syncId: syncId,
          itemType: itemType,
          widgetRef: _appRef,
        ).notifier,
      ),
      5 => _appRef.read(
        traktTvProvider(
          syncId: syncId,
          itemType: itemType,
          widgetRef: _appRef,
        ).notifier,
      ),
      6 => _appRef.read(
        localTrackerProvider(
          syncId: syncId,
          itemType: itemType,
          widgetRef: _appRef,
        ).notifier,
      ),
      _ => throw Exception('Unsupported syncId: $syncId'),
    };
  }

  void writeBack(Track t) {
    _appRef
        .read(tracksProvider(syncId: t.syncId!).notifier)
        .updateTrackManga(t, itemType!);
  }

  Future updateManga() async {
    final syncId = track!.syncId!;
    Track updateTrack = await getNotifier(syncId)
        .update(track!, _linkedAsManga);
    writeBack(updateTrack);
  }

  int getScoreMaxValue() {
    final syncId = track!.syncId!;
    if (syncId == 2) {
      final tracker = getNotifier(syncId);
      return tracker.getScoreValue().$1;
    } else {
      return 10;
    }
  }

  String getTextMapper(String numberText) {
    final syncId = track!.syncId!;
    if (syncId == 2) {
      final tracker = getNotifier(syncId);
      return tracker.displayScore(int.parse(numberText));
    } else {
      return numberText;
    }
  }

  int getScoreStep() {
    final syncId = track!.syncId!;
    if (syncId == 2) {
      final tracker = getNotifier(syncId);
      return tracker.getScoreValue().$2;
    } else {
      return 1;
    }
  }

  String displayScore(int score) {
    final syncId = track!.syncId!;
    if (syncId == 2) {
      final tracker = getNotifier(syncId);
      return tracker.displayScore(score);
    } else {
      return score.toString();
    }
  }

  /// For a search or a list: where a new link goes (see [tracksAsManga]).
  bool get _isManga => tracksAsManga(itemType, track?.syncId);

  /// For the entry [track] links to: the side it was linked on.
  bool get _linkedAsManga =>
      tracksAsManga(itemType, track?.syncId, linked: track);

  Future setTrackSearch(
    TrackSearch trackSearch,
    int mangaId,
    int syncId,
  ) async {
    Track? findManga;
    final isManga = tracksAsManga(itemType, syncId);
    final newTrack = Track(
      mangaId: mangaId,
      score: 0,
      syncId: syncId,
      mediaId: trackSearch.mediaId,
      trackingUrl: trackSearch.trackingUrl,
      title: trackSearch.title,
      lastChapterRead: 0,
      totalChapter: trackSearch.totalChapter,
      status: isManga ? TrackStatus.planToRead : TrackStatus.planToWatch,
      startedReadingDate: 0,
      finishedReadingDate: 0,
    );
    final tracker = getNotifier(syncId);

    if (syncId == TrackerProviders.myAnimeList.syncId) {
      findManga = await tracker.findLibItem(newTrack, isManga);
    } else if (syncId == TrackerProviders.anilist.syncId) {
      findManga = await tracker.findLibItem(newTrack, isManga);
      findManga ??= await tracker.update(newTrack, isManga);
    } else if (syncId == TrackerProviders.kitsu.syncId) {
      findManga = await tracker.update(newTrack, isManga);
    } else if (syncId == TrackerProviders.simkl.syncId) {
      findManga = await tracker.findLibItem(newTrack, isManga);
    } else if (syncId == TrackerProviders.trakt.syncId) {
      findManga = await tracker.findLibItem(newTrack, isManga);
    }
    writeBack(findManga!);
  }

  /// Starts tracking [manga] on the local tracker: there is nothing to
  /// search for, the entry is the series itself.
  Future<void> trackLocally(Manga manga) async {
    final track = newLocalTrack(manga, await manga.chapters.count());
    writeBack(
      await getNotifier(track.syncId!)
          .update(track, tracksAsManga(itemType, track.syncId)),
    );
  }

  List<TrackStatus> getStatusList() {
    List<TrackStatus> list = [];
    final syncId = track!.syncId!;
    final tracker = getNotifier(syncId);
    List<TrackStatus> statusList = tracker.statusList(_linkedAsManga);
    for (var element in TrackStatus.values) {
      if (statusList.contains(element)) {
        list.add(element);
      }
    }
    return list;
  }

  Future<Track?> findManga() async {
    final syncId = track!.syncId!;
    final tracker = getNotifier(syncId);
    return await tracker.findLibItem(track!, _linkedAsManga);
  }

  Future<List<TrackSearch>?> search(String query) async {
    final syncId = track!.syncId!;
    final tracker = getNotifier(syncId);
    return await tracker.search(query, _isManga);
  }

  Future<List<TrackSearch>?> fetchGeneralData({String? rankingType}) async {
    final syncId = track!.syncId!;
    final tracker = getNotifier(syncId);
    return rankingType != null
        ? await tracker.fetchGeneralData(
            isManga: _isManga,
            rankingType: rankingType,
          )
        : await tracker.fetchGeneralData(isManga: _isManga);
  }

  Future<List<TrackSearch>?> fetchUserData() async {
    final syncId = track!.syncId!;
    final tracker = getNotifier(syncId);
    return await tracker.fetchUserData(isManga: _isManga);
  }

  // AniList exclusive: Plan to read / Plan to watch
  Future<List<TrackSearch>?> fetchPlanningData() async {
    final syncId = track!.syncId!;
    if (syncId != TrackerProviders.anilist.syncId) return [];
    final tracker = _appRef.read(
      anilistProvider(
        syncId: syncId,
        itemType: itemType,
        widgetRef: _appRef,
      ).notifier,
    );
    return await tracker.fetchPlanningData(isManga: _isManga);
  }

  // Trakt exclusive: Watchlist
  Future<List<TrackSearch>?> fetchWatchlistData() async {
    final syncId = track!.syncId!;
    if (syncId != TrackerProviders.trakt.syncId) return [];
    final tracker = _appRef.read(
      traktTvProvider(
        syncId: syncId,
        itemType: itemType,
        widgetRef: _appRef,
      ).notifier,
    );
    return await tracker.fetchWatchlistData(isManga: _isManga);
  }

  Future<bool> checkRefresh() async {
    final syncId = track!.syncId!;
    final tracker = getNotifier(syncId);
    return await tracker.checkRefresh();
  }
}

@riverpod
class LastTrackerLibraryLocationState
    extends _$LastTrackerLibraryLocationState {
  @override
  (int, bool) build() {
    final value = settingsRepository.current.lastTrackerLibraryLocation;
    if (value != null) {
      final data = value.split(",");
      return (int.parse(data[0]), bool.parse(data[1]));
    }
    return (TrackerProviders.myAnimeList.syncId, false);
  }

  void set((int, bool) value) {
    final val = "${value.$1},${value.$2}";
    state = value;
    settingsRepository.update((s) => s.lastTrackerLibraryLocation = val);
  }
}
