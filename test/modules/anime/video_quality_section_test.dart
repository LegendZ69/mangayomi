import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/utils/video_prefs.dart';
import 'package:mangayomi/modules/anime/widgets/player_settings_sections.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  Future<(List<VideoPrefs>, int)> pump(
    WidgetTester tester, {
    required List<VideoPrefs> options,
    required bool isLocal,
    required VideoPrefs current,
  }) async {
    final selected = <VideoPrefs>[];
    var done = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoQualitySectionWidget(
            videoQuality: options,
            isLocal: isLocal,
            localQualityLabel: 'Episode 1',
            currentVideo: current,
            onSelect: selected.add,
            onDone: () => done++,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(InkWell).first);
    await tester.pump();
    return (selected, done);
  }

  testWidgets('the only track of a local file is not selected again', (
    tester,
  ) async {
    // Selecting stopped the player, which left nothing loaded.
    final (selected, done) = await pump(
      tester,
      isLocal: true,
      options: [
        VideoPrefs(
          videoTrack: VideoTrack('1', null, null, w: 1920, h: 1080),
          isLocal: true,
        ),
      ],
      // The file the episode was opened with, not one of mpv's track ids.
      current: VideoPrefs(
        videoTrack: VideoTrack('/x/ep.mp4', 'Episode 1', 'Episode 1'),
      ),
    );
    expect(selected, isEmpty);
    expect(done, 1);
  });

  testWidgets('another stream quality is selected', (tester) async {
    final (selected, done) = await pump(
      tester,
      isLocal: false,
      options: [
        VideoPrefs(
          videoTrack: VideoTrack('https://a/720', '720p', '720p'),
          isLocal: false,
        ),
      ],
      current: VideoPrefs(
        videoTrack: VideoTrack('https://a/1080', '1080p', '1080p'),
      ),
    );
    expect(selected, hasLength(1));
    expect(done, 1);
  });
}
