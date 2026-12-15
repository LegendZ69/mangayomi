import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// "2X" at the top of the video while a held press plays it at double
/// speed ([active]); nothing otherwise. A layer of the player's stack, kept
/// apart so the player's own file stays under its line ceiling.
class DoubleSpeedIndicator extends StatelessWidget {
  const DoubleSpeedIndicator({super.key, required this.active});

  final ValueListenable<bool> active;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: AlignmentDirectional.center,
      children: [
        Positioned(
          top: 30,
          child: ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (context, snapshot, _) {
              return Text.rich(
                textAlign: TextAlign.center,
                TextSpan(
                  style: TextStyle(
                    background: Paint()
                      ..color = context.shiori.color.ink0
                      ..strokeWidth = 30.0
                      ..strokeJoin = StrokeJoin.round
                      ..style = PaintingStyle.stroke,
                  ),
                  children: snapshot
                      ? [
                          TextSpan(
                            text: " 2X ",
                            style: TextStyle(
                              fontSize: context.shiori.text.body.fontSize,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Icon(Symbols.fast_forward_rounded, fill: 1),
                          ),
                        ]
                      : [],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
