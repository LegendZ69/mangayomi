import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// The way on from the edge of a novel chapter, over the page: the next
/// chapter at the foot once the end is reached, the previous one at the top
/// when the start is pushed against.
///
/// It sits over the reader's tap zones, which cover the whole page, so it
/// is an overlay like the auto-scroll button and not a button in the text.
/// Hidden, it fades out and takes no taps, and the zones under it work as
/// before.
class NovelChapterEdgePill extends StatelessWidget {
  const NovelChapterEdgePill({
    super.key,
    required this.visible,
    required this.alignment,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
    this.trailingIcon,
    this.emphasized = false,
    this.clearOfEdge = true,
  });

  final bool visible;

  /// [Alignment.topCenter] or [Alignment.bottomCenter]: the edge it keeps to.
  final Alignment alignment;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? tooltip;
  final IconData? trailingIcon;

  /// The accent fill of a row's one action: the next chapter, not the way
  /// back to the series.
  final bool emphasized;

  /// Whether it stands at the screen's edge, clear of the system bars and of
  /// the progress strip at the foot; false when another bar (the speech
  /// player) is under it and keeps it off the edge already.
  final bool clearOfEdge;

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    final atTop = alignment.y < 0;
    final padding = !clearOfEdge
        ? const EdgeInsets.symmetric(vertical: ShioriSpace.s8)
        : atTop
        ? EdgeInsets.only(top: insets.top + ShioriSpace.s12)
        : EdgeInsets.only(bottom: insets.bottom + ShioriSpace.s24);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: ShioriMotion.of(context, ShioriMotion.standard),
        child: ExcludeFocus(
          excluding: !visible,
          child: Padding(
            padding: padding.add(
              const EdgeInsets.symmetric(horizontal: ShioriSpace.s16),
            ),
            child: Align(
              alignment: alignment,
              heightFactor: 1,
              child: ShioriOverlayPill(
                icon: icon,
                label: label,
                tooltip: tooltip,
                trailingIcon: trailingIcon,
                emphasized: emphasized,
                onTap: onTap,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
