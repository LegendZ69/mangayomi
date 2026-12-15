import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Hides the mouse pointer once it has been still for [after], while
/// [active]; the first move or click brings it back. The readers turn it on
/// while their bars are hidden, so the arrow does not sit on the page for a
/// whole chapter, as the video player already does.
///
/// Every pointer goes through it to what lies under it: it can lie over the
/// page as the top layer of a Stack, without a [child], instead of wrapping
/// the reader. A touch sends no hover, and a click only wakes it.
class IdlePointer extends StatefulWidget {
  const IdlePointer({
    super.key,
    required this.active,
    this.after = const Duration(seconds: 2),
    this.child,
  });

  final bool active;

  /// How long the pointer stays still before it hides. A delay, not an
  /// animation: nothing fades.
  final Duration after;

  /// What the pointer hides over; without one, the space it is given.
  final Widget? child;

  @override
  State<IdlePointer> createState() => _IdlePointerState();
}

class _IdlePointerState extends State<IdlePointer> {
  Timer? _timer;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _arm();
  }

  @override
  void didUpdateWidget(IdlePointer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _arm();
    } else {
      _timer?.cancel();
      _show();
    }
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(widget.after, () {
      if (mounted) setState(() => _hidden = true);
    });
  }

  void _show() {
    if (_hidden) setState(() => _hidden = false);
  }

  void _wake() {
    _show();
    if (widget.active) _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      // Deferring leaves the cursor to what is under it: the page, a bar.
      cursor: _hidden ? SystemMouseCursors.none : MouseCursor.defer,
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onHover: (_) => _wake(),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _wake(),
        child: widget.child ?? const SizedBox.expand(),
      ),
    );
  }
}
