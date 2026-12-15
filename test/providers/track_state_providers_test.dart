import 'dart:async';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/providers/track_state_providers.dart';
import 'package:mangayomi/services/trackers/local_tracker.dart';
import 'package:material_ui/material_ui.dart';

/// A local tracker that answers when the test says so, and notes which side
/// it was asked about.
class _SlowLocalTracker extends LocalTracker {
  _SlowLocalTracker(this.answer, this.sides);

  final Completer<Track> answer;
  final List<bool> sides;

  @override
  Future<Track> update(Track track, bool isManga) {
    sides.add(isManga);
    return answer.future;
  }
}

/// Keeps what is written back instead of storing it.
class _RecordingTracks extends Tracks {
  _RecordingTracks(this.written);

  final List<Track> written;

  @override
  TrackPreference? build({required int? syncId}) => null;

  @override
  void updateTrackManga(Track track, ItemType itemType) => written.add(track);
}

/// Stands for a screen's WidgetRef, which throws once the screen is gone.
class _ScreenRef {
  _ScreenRef(this.container);

  final ProviderContainer container;
  bool _closed = false;

  void close() => _closed = true;

  T read<T>(ProviderListenable<T> provider) {
    if (_closed) throw StateError('Using "ref" when a widget is unmounted');
    return container.read(provider);
  }
}

Track _track({
  int syncId = 6,
  TrackStatus status = TrackStatus.reading,
  String? trackingUrl,
}) => Track(
  syncId: syncId,
  mangaId: 1,
  status: status,
  lastChapterRead: 3,
  trackingUrl: trackingUrl,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a tracker call outlives the screen that started it', () {
    late Completer<Track> answer;
    late List<Track> written;
    late List<bool> sides;
    late ProviderContainer container;

    setUp(() {
      answer = Completer<Track>();
      written = [];
      sides = [];
      container = ProviderContainer(
        overrides: [
          localTrackerProvider.overrideWith2(
            (_) => _SlowLocalTracker(answer, sides),
          ),
          tracksProvider.overrideWith2((_) => _RecordingTracks(written)),
        ],
      );
      addTearDown(container.dispose);
    });

    // Closing the tracking sheet before the tracker answered threw, and the
    // answer was never stored.
    test('the answer is stored after the sheet is closed', () async {
      final screenRef = _ScreenRef(container);
      final track = _track();
      final sent = screenRef
          .read(
            trackStateProvider(
              track: track,
              itemType: ItemType.manga,
              widgetRef: screenRef,
            ).notifier,
          )
          .updateManga();

      screenRef.close();
      answer.complete(track);
      await sent;

      expect(written, [track]);
    });

    test('a novel is sent as reading material', () async {
      final screenRef = _ScreenRef(container);
      final track = _track();
      answer.complete(track);
      await screenRef
          .read(
            trackStateProvider(
              track: track,
              itemType: ItemType.novel,
              widgetRef: screenRef,
            ).notifier,
          )
          .updateManga();

      expect(sides, [true]);
    });
  });

  // Nobody awaits it: the reader that sent it is closing.
  testWidgets('a tracker that fails does not escape the sync', (tester) async {
    // Where the toast that says so is shown.
    await tester.pumpWidget(
      MaterialApp(
        builder: BotToastInit(),
        navigatorObservers: [BotToastNavigatorObserver()],
        home: const SizedBox(),
      ),
    );
    final container = ProviderContainer();

    await expectLater(
      container
          .read(trackerSyncProvider.notifier)
          .update(_track(syncId: 99), ItemType.manga),
      completes,
    );

    container.dispose();
    // The toast's own timer.
    await tester.pump(const Duration(seconds: 7));
  });

  group('tracksAsManga', () {
    final mal = TrackerProviders.myAnimeList.syncId;

    test('manga and novels are read, anime watched', () {
      expect(tracksAsManga(ItemType.manga, mal), isTrue);
      expect(tracksAsManga(ItemType.novel, mal), isTrue);
      expect(
        tracksAsManga(ItemType.novel, TrackerProviders.anilist.syncId),
        isTrue,
      );
      expect(
        tracksAsManga(ItemType.novel, TrackerProviders.kitsu.syncId),
        isTrue,
      );
      expect(
        tracksAsManga(ItemType.novel, TrackerProviders.local.syncId),
        isTrue,
      );
      expect(tracksAsManga(ItemType.anime, mal), isFalse);
      expect(tracksAsManga(null, mal), isFalse);
    });

    test('Simkl and Trakt keep a novel where it was', () {
      expect(
        tracksAsManga(ItemType.novel, TrackerProviders.simkl.syncId),
        isFalse,
      );
      expect(
        tracksAsManga(ItemType.novel, TrackerProviders.trakt.syncId),
        isFalse,
      );
      expect(
        tracksAsManga(ItemType.manga, TrackerProviders.simkl.syncId),
        isTrue,
      );
    });

    // Its id on the manga side is another title.
    test('a novel linked on the anime side stays there', () {
      expect(
        tracksAsManga(
          ItemType.novel,
          mal,
          linked: _track(
            syncId: mal,
            status: TrackStatus.completed,
            trackingUrl: 'https://myanimelist.net/anime/21',
          ),
        ),
        isFalse,
      );
      expect(
        tracksAsManga(
          ItemType.novel,
          TrackerProviders.anilist.syncId,
          linked: _track(
            syncId: TrackerProviders.anilist.syncId,
            status: TrackStatus.watching,
            trackingUrl: '',
          ),
        ),
        isFalse,
      );
      expect(
        tracksAsManga(
          ItemType.novel,
          mal,
          linked: _track(
            syncId: mal,
            trackingUrl: 'https://myanimelist.net/manga/21',
          ),
        ),
        isTrue,
      );
    });

    // The local tracker has one side: an old "watching" is not a link.
    test('a local novel is read whatever its status says', () {
      final local = TrackerProviders.local.syncId;
      expect(
        tracksAsManga(
          ItemType.novel,
          local,
          linked: _track(
            syncId: local,
            status: TrackStatus.watching,
            trackingUrl: '',
          ),
        ),
        isTrue,
      );
    });
  });
}
