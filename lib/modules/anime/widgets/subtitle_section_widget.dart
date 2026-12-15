import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/video.dart' as vid;
import 'package:mangayomi/modules/anime/utils/audio_track_label.dart';
import 'package:mangayomi/modules/anime/utils/mpv_subtitle_options.dart';
import 'package:mangayomi/modules/anime/utils/track_list_builder.dart';
import 'package:mangayomi/modules/anime/widgets/search_subtitles.dart';
import 'package:mangayomi/modules/anime/widgets/unified_settings_sheet.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:media_kit/media_kit.dart';

/// The player settings sheet's "subtitle" section: delay/speed steppers plus
/// one row per available subtitle track (from the player and from the
/// source's own subtitle list), and actions to load a local file or search
/// online. The steppers ([SubtitleTimingRows]) keep local, UI-only state -
/// the actual committed mpv property is driven by the text controllers'
/// listeners, owned by the caller.
class SubtitleSectionWidget extends StatefulWidget {
  final Player player;
  final List<vid.Video> videos;
  final bool isLocal;
  final Chapter episode;
  final SubtitleTrack? effectiveSubtitleTrack;
  final bool Function(SubtitleTrack? candidate, SubtitleTrack? effective)
  isTrackSelected;
  final Future<void> Function(SubtitleTrack track) onSetSubtitleTrack;
  final TextEditingController subDelayController;
  final TextEditingController subSpeedController;
  final VoidCallback onDone;

  const SubtitleSectionWidget({
    super.key,
    required this.player,
    required this.videos,
    required this.isLocal,
    required this.episode,
    required this.effectiveSubtitleTrack,
    required this.isTrackSelected,
    required this.onSetSubtitleTrack,
    required this.subDelayController,
    required this.subSpeedController,
    required this.onDone,
  });

  @override
  State<SubtitleSectionWidget> createState() => _SubtitleSectionWidgetState();
}

class _SubtitleSectionWidgetState extends State<SubtitleSectionWidget> {
  @override
  Widget build(BuildContext context) {
    final uniqueSubtitle = buildUniqueSubtitleOptions(
      player: widget.player,
      videos: widget.videos,
      isLocal: widget.isLocal,
    );
    final effective = widget.effectiveSubtitleTrack;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ShioriSpace.s8),
      child: Column(
        children: [
          SubtitleTimingRows(
            subDelayController: widget.subDelayController,
            subSpeedController: widget.subSpeedController,
          ),
          SettingsSectionLabel(context.l10n.tracks),
          ...uniqueSubtitle.map((sub) {
            final isNone = sub.subtitle?.id == "no";
            final title = isNone
                ? context.l10n.off
                : (sub.title ?? subtitleTrackLabel(sub.subtitle));
            final selected = isNone
                ? (effective == null || effective.id == "no")
                : widget.isTrackSelected(sub.subtitle, effective);
            return SettingsOptionRow(
              label: title,
              selected: selected,
              onTap: () {
                widget.onDone();
                try {
                  unawaited(widget.onSetSubtitleTrack(sub.subtitle!));
                } catch (_) {}
              },
            );
          }),
          SettingsActionRow(
            label: context.l10n.load_own_subtitles,
            icon: Symbols.file_open_rounded,
            onTap: () async {
              try {
                final file = await FilePicker.pickFile(
                  linuxOptions: const LinuxOptions(lockParentWindow: true),
                );

                if (file != null && context.mounted) {
                  final track = SubtitleTrack.uri(file.path!);
                  unawaited(widget.onSetSubtitleTrack(track));
                }
                if (!context.mounted) return;
                widget.onDone();
              } catch (e) {
                botToast(context.l10n.error_with_message(e));
                widget.onDone();
              }
            },
          ),
          SettingsActionRow(
            label: context.l10n.search_subtitles,
            icon: Symbols.search_rounded,
            onTap: () async {
              try {
                final subtitle = await subtitlesSearchraggableMenu(
                  context,
                  chapter: widget.episode,
                  isLocal: widget.isLocal,
                );
                if (subtitle != null && context.mounted) {
                  final track = SubtitleTrack.uri(
                    subtitle.url!,
                    title: subtitle.language,
                    language: subtitle.language,
                  );
                  unawaited(widget.onSetSubtitleTrack(track));
                }
                if (!context.mounted) return;
                widget.onDone();
              } catch (_) {
                botToast(context.l10n.error);
                widget.onDone();
              }
            },
          ),
        ],
      ),
    );
  }
}

/// The subtitle section's heading and its delay and speed steppers. Their
/// own widget, apart from the track list that needs a player.
class SubtitleTimingRows extends StatefulWidget {
  final TextEditingController subDelayController;
  final TextEditingController subSpeedController;

  const SubtitleTimingRows({
    super.key,
    required this.subDelayController,
    required this.subSpeedController,
  });

  @override
  State<SubtitleTimingRows> createState() => _SubtitleTimingRowsState();
}

class _SubtitleTimingRowsState extends State<SubtitleTimingRows> {
  // The last valid values, put back when the field holds no number.
  late int _subDelay = int.tryParse(widget.subDelayController.text) ?? 0;
  late double _subSpeed =
      parseSubtitleSpeed(widget.subSpeedController.text) ?? 1;

  // A step starts from what the field shows: the player applies a typed
  // value at once, without a submit (which the iPhone's decimal pad has no
  // key for), and stepping from the last submitted one overwrote it.
  void _stepDelay(int step) => setState(() {
    _subDelay =
        (int.tryParse(widget.subDelayController.text.trim()) ?? _subDelay) +
        step;
    final text = "$_subDelay";
    widget.subDelayController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  void _stepSpeed(double step) => setState(() {
    final base = parseSubtitleSpeed(widget.subSpeedController.text);
    _subSpeed = ((base ?? _subSpeed) + step).clamp(0.1, 10.0);
    final text = _subSpeed.toStringAsFixed(2);
    widget.subSpeedController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: ShioriSpace.s16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.subtitle_delay_text,
                  // From the theme: the sheet is light in the light theme,
                  // where a fixed white could not be read.
                  style: context.shiori.text.row.copyWith(
                    color: context.shiori.color.fgMuted,
                  ),
                ),
              ),
              IconButton(
                tooltip: context.l10n.refresh,
                onPressed: () {
                  setState(() {
                    _subDelay = 0;
                    widget.subDelayController.value = const TextEditingValue(
                      text: "0",
                      selection: TextSelection.collapsed(offset: 1),
                    );
                    _subSpeed = 1;
                    widget.subSpeedController.value = const TextEditingValue(
                      text: "1.00",
                      selection: TextSelection.collapsed(offset: 4),
                    );
                  });
                },
                icon: Icon(
                  Symbols.refresh_rounded,
                  fill: 1,
                  color: context.shiori.color.fg,
                  size: 18,
                ),
              ),
            ],
          ),
        ),
        SettingsStepperRow(
          label: context.l10n.subtitle_delay,
          controller: widget.subDelayController,
          suffix: ' ms',
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          onDecrement: () => _stepDelay(-50),
          onIncrement: () => _stepDelay(50),
          onSubmitted: (text) {
            final val = int.tryParse(text.trim());
            if (val != null) {
              setState(() {
                _subDelay = val;
                final str = "$val";
                widget.subDelayController.value = TextEditingValue(
                  text: str,
                  selection: TextSelection.collapsed(offset: str.length),
                );
              });
            } else {
              final str = "$_subDelay";
              widget.subDelayController.value = TextEditingValue(
                text: str,
                selection: TextSelection.collapsed(offset: str.length),
              );
            }
          },
        ),
        SettingsStepperRow(
          label: context.l10n.subtitle_speed,
          controller: widget.subSpeedController,
          suffix: 'x',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onDecrement: () => _stepSpeed(-0.01),
          onIncrement: () => _stepSpeed(0.01),
          onSubmitted: (text) {
            final val = parseSubtitleSpeed(text);
            if (val != null) {
              setState(() {
                _subSpeed = val.clamp(0.1, 10.0);
                final str = _subSpeed.toStringAsFixed(2);
                widget.subSpeedController.value = TextEditingValue(
                  text: str,
                  selection: TextSelection.collapsed(offset: str.length),
                );
              });
            } else {
              final str = _subSpeed.toStringAsFixed(2);
              widget.subSpeedController.value = TextEditingValue(
                text: str,
                selection: TextSelection.collapsed(offset: str.length),
              );
            }
          },
        ),
      ],
    );
  }
}
