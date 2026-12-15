import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/anime/providers/anime_player_controller_provider.dart';
import 'package:mangayomi/modules/anime/widgets/play_or_pause_button.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:shiori/shiori.dart';

/// The controls in the middle of the picture: the previous and the next
/// episode, and play in the accent between them, the one control the eye
/// goes to. A jump within the episode is a double tap on either side.
///
/// [hasPrevEpisode] and [hasNextEpisode] are the controller's
/// hasPreviousEpisode and hasNextEpisode, the same neighbours as
/// getPrevEpisode and getNextEpisode pick (testing the index by hand had them
/// swapped: on the first episode Previous threw and Next did nothing), read
/// once by the caller. [openEpisode] is the player's own way to the next
/// page, which lets this one go first.
List<Widget> mobilePrimaryButtonBar(
  BuildContext context,
  GlobalKey<VideoState> key,
  AnimeStreamController streamController,
  VideoController controller, {
  required bool hasPrevEpisode,
  required bool hasNextEpisode,
  required void Function(Chapter episode) openEpisode,
  FocusNode? playPauseFocus,
}) {
  final isFullScreen = isFullscreen(context);
  final l10n = context.l10n;
  void open(Chapter episode) {
    if (isFullScreen) key.currentState?.exitFullscreen();
    openEpisode(episode);
  }

  return [
    const Spacer(flex: 2),
    ShioriOverlayIconButton(
      onPressed: hasPrevEpisode
          ? () => open(streamController.getPrevEpisode())
          : null,
      tooltip: l10n.previous_episode,
      size: 30,
      icon: const Icon(Symbols.skip_previous_rounded, fill: 1),
    ),
    const Spacer(),
    CustomPlayOrPauseButton(controller: controller, focusNode: playPauseFocus),
    const Spacer(),
    ShioriOverlayIconButton(
      onPressed: hasNextEpisode
          ? () => open(streamController.getNextEpisode())
          : null,
      tooltip: l10n.next_episode,
      size: 30,
      icon: const Icon(Symbols.skip_next_rounded, fill: 1),
    ),
    const Spacer(flex: 2),
  ];
}
