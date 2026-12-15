import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/widgets/side_swipe_detector.dart';

Widget _host({
  required TextDirection direction,
  required ScrollPhysics physics,
  required int initialPage,
  required List<String> calls,
}) => MaterialApp(
  home: Directionality(
    textDirection: direction,
    child: SideSwipeDetector(
      onNext: () => calls.add('next'),
      onPrevious: () => calls.add('previous'),
      child: PageView(
        controller: PageController(initialPage: initialPage),
        physics: physics,
        children: const [
          ColoredBox(color: Colors.black),
          ColoredBox(color: Colors.white),
        ],
      ),
    ),
  ),
);

/// Drags the finger [dx] sideways in small steps, the way a real pull goes.
Future<void> _pull(WidgetTester tester, double dx) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(PageView)),
  );
  for (var i = 0; i < 20; i++) {
    await gesture.moveBy(Offset(dx / 20, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  const physics = {
    'clamping': ClampingScrollPhysics(),
    'bouncing': BouncingScrollPhysics(),
  };

  for (final MapEntry(key: name, value: scroll) in physics.entries) {
    group('$name pages', () {
      // Toward the start side goes to the next, as a page turns: leftwards
      // left to right, rightwards right to left.
      for (final direction in TextDirection.values) {
        final towardNext = direction == TextDirection.ltr ? -400.0 : 400.0;

        testWidgets('${direction.name}: a pull past the last page is next', (
          tester,
        ) async {
          final calls = <String>[];
          await tester.pumpWidget(
            _host(
              direction: direction,
              physics: scroll,
              initialPage: 1,
              calls: calls,
            ),
          );
          await _pull(tester, towardNext);
          expect(calls, ['next']);
        });

        testWidgets(
          '${direction.name}: a pull before the first page is previous',
          (tester) async {
            final calls = <String>[];
            await tester.pumpWidget(
              _host(
                direction: direction,
                physics: scroll,
                initialPage: 0,
                calls: calls,
              ),
            );
            await _pull(tester, -towardNext);
            expect(calls, ['previous']);
          },
        );
      }
    });
  }
}
