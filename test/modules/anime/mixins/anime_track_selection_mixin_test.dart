import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/mixins/anime_track_selection_mixin.dart';
import 'package:mangayomi/modules/anime/utils/video_prefs.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  group('applyVideoQualitySelection', () {
    List<String> apply(VideoPrefs quality, {required bool isLocalMedia}) {
      final calls = <String>[];
      applyVideoQualitySelection(
        quality,
        isLocalMedia: isLocalMedia,
        switchTrack: (track) => calls.add('switch ${track.id}'),
        reopen: () => calls.add('reopen'),
      );
      return calls;
    }

    test('an embedded track of the open file is switched in place', () {
      // Stopping first unloaded the file, and nothing loaded it back.
      final quality = VideoPrefs(
        videoTrack: const VideoTrack('1', null, null),
        isLocal: true,
      );
      expect(apply(quality, isLocalMedia: true), ['switch 1']);
    });

    test('another quality reopens the media', () {
      final quality = VideoPrefs(
        videoTrack: const VideoTrack('https://x/720.m3u8', '720p', '720p'),
        isLocal: false,
      );
      expect(apply(quality, isLocalMedia: false), ['reopen']);
    });
  });

  group('track selection', () {
    test('embedded tracks sharing a title are told apart by id', () {
      expect(
        audioTrackMatches(
          const AudioTrack('1', 'Stereo', 'jpn'),
          const AudioTrack('2', 'Stereo', 'eng'),
        ),
        isFalse,
      );
      expect(
        subtitleTrackMatches(
          const SubtitleTrack('3', 'Full', 'eng'),
          const SubtitleTrack('4', 'Full', 'fre'),
        ),
        isFalse,
      );
    });

    test('an added track matches the entry mpv made for it', () {
      expect(
        audioTrackMatches(
          AudioTrack.uri('https://x/en.m4a', title: 'English'),
          const AudioTrack('3', 'English', 'English'),
        ),
        isTrue,
      );
      expect(
        subtitleTrackMatches(
          const SubtitleTrack('5', 'English', 'English'),
          SubtitleTrack.data('WEBVTT', title: 'English'),
        ),
        isTrue,
      );
    });

    test('the same id matches, auto and off never do', () {
      expect(
        audioTrackMatches(
          const AudioTrack('1', null, null),
          const AudioTrack('1', null, null),
        ),
        isTrue,
      );
      expect(audioTrackMatches(AudioTrack.auto(), AudioTrack.auto()), isFalse);
      expect(
        subtitleTrackMatches(SubtitleTrack.no(), SubtitleTrack.no()),
        isFalse,
      );
    });
  });

  group('isPlaybackOpenError', () {
    test('recognizes a media that could not be loaded', () {
      expect(isPlaybackOpenError('Failed to open https://x/y.m3u8.'), isTrue);
      expect(
        isPlaybackOpenError(
          "Cannot open file '/a/b.mkv': No such file or directory",
        ),
        isTrue,
      );
      expect(isPlaybackOpenError('Failed to recognize file format.'), isTrue);
    });

    test('leaves other errors alone', () {
      expect(
        isPlaybackOpenError(
          "Failed to initialize a decoder for codec 'truehd'.",
        ),
        isFalse,
      );
      expect(isPlaybackOpenError('tcp: Connection refused'), isFalse);
      expect(isPlaybackOpenError(''), isFalse);
    });
  });
}
