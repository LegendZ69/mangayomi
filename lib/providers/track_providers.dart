import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'track_providers.g.dart';

@riverpod
class Tracks extends _$Tracks {
  @override
  TrackPreference? build({required int? syncId}) {
    return trackRepository.getPreferenceById(syncId!);
  }

  void setRefreshing(bool refreshing) {
    if (state != null) {
      state!.refreshing = refreshing;
      trackRepository.savePreference(state!);
    }
  }

  // login() and logout() change what the provider holds as well as the row.
  // While something watches the provider (the tracker library's title) it is
  // not read again, and setRefreshing() saves the whole row it holds: after a
  // token refresh that put the expired token back over the new one.
  void login(TrackPreference trackPreference) {
    state = trackPreference;
    trackRepository.savePreference(trackPreference);
  }

  void logout() {
    state = null;
    trackRepository.deletePreference(syncId!);
  }

  void updateTrackManga(Track track, ItemType itemType) {
    final tra = trackRepository.getBySyncIdAndMangaId(syncId, track.mangaId);
    if (tra.isNotEmpty) {
      if (tra.first.mediaId != track.mangaId) {
        track.id = tra.first.id;
      }
    }

    trackRepository.save(
      track
        ..syncId = syncId
        ..itemType = itemType,
    );
  }

  void deleteTrackManga(Track track) {
    trackRepository.delete(track);
  }
}

@riverpod
class UpdateProgressAfterReadingState
    extends _$UpdateProgressAfterReadingState {
  @override
  bool build() {
    return settingsRepository.current.updateProgressAfterReading ?? true;
  }

  void set(bool value) {
    state = value;
    settingsRepository.update((s) => s.updateProgressAfterReading = value);
  }
}
