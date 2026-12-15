import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/video.dart' as vid;
import 'package:mangayomi/modules/anime/utils/track_list_builder.dart';
import 'package:media_kit/media_kit.dart';

/// The builders only read the loaded tracks; a player with none loaded.
class _NoTracksPlayer extends Fake implements Player {
  @override
  PlayerState get state => const PlayerState();
}

void main() {
  final player = _NoTracksPlayer();

  group('source tracks without a file', () {
    test('are left out of the subtitle list instead of throwing', () {
      final options = buildUniqueSubtitleOptions(
        player: player,
        videos: [
          vid.Video(
            'https://host/ep.m3u8',
            '1080p',
            'https://host/ep.m3u8',
            subtitles: [
              vid.Track(label: 'Broken'),
              vid.Track(file: '', label: 'Empty'),
              vid.Track(file: 'https://host/en.vtt', label: 'English'),
            ],
          ),
        ],
        isLocal: false,
      );

      // "None" first, then the one track that can be loaded.
      expect(options, hasLength(2));
      expect(options.first.subtitle?.id, 'no');
      expect(options.last.subtitle?.id, 'https://host/en.vtt');
    });

    test('are left out of the audio list instead of throwing', () {
      final options = buildUniqueAudioOptions(
        player: player,
        videos: [
          vid.Video(
            'https://host/ep.m3u8',
            '1080p',
            'https://host/ep.m3u8',
            audios: [
              vid.Track(label: 'Broken'),
              vid.Track(file: '', label: 'Empty'),
              vid.Track(file: 'https://host/ja.m4a', label: 'Japanese'),
            ],
          ),
        ],
        isLocal: false,
      );

      expect(options, hasLength(2));
      expect(options.first.audio?.id, 'no');
      expect(options.last.audio?.id, 'https://host/ja.m4a');
    });
  });
}
