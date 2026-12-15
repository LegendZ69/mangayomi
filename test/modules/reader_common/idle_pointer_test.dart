import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/reader_common/widgets/idle_pointer.dart';
import 'package:material_ui/material_ui.dart';

/// A page with the pointer over it, as the readers lay it: the layer on top
/// of a Stack, a link under it.
Widget _page({required bool active, VoidCallback? onTap}) => MaterialApp(
  home: Scaffold(
    body: Stack(
      children: [
        Center(
          // A link on the page: a cursor of its own, and a click.
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(onTap: onTap, child: const Text('Page')),
          ),
        ),
        Positioned.fill(child: IdlePointer(active: active)),
      ],
    ),
  ),
);

void main() {
  MouseCursor? cursor() =>
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);

  Future<TestGesture> mouseOver(WidgetTester tester, Offset at) async {
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      pointer: 1,
    );
    await gesture.addPointer(location: at);
    addTearDown(gesture.removePointer);
    await tester.pump();
    return gesture;
  }

  testWidgets('a still pointer hides after two seconds, and a move shows it', (
    tester,
  ) async {
    await tester.pumpWidget(_page(active: true));
    final gesture = await mouseOver(tester, const Offset(10, 10));
    expect(cursor(), SystemMouseCursors.basic);

    await tester.pump(const Duration(milliseconds: 1900));
    expect(cursor(), SystemMouseCursors.basic);
    await tester.pump(const Duration(milliseconds: 200));
    expect(cursor(), SystemMouseCursors.none);

    await gesture.moveBy(const Offset(5, 5));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.basic);

    // A move starts the wait over.
    await tester.pump(const Duration(seconds: 1));
    await gesture.moveBy(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(cursor(), SystemMouseCursors.basic);
    await tester.pump(const Duration(milliseconds: 600));
    expect(cursor(), SystemMouseCursors.none);
  });

  testWidgets('inactive, the pointer never hides', (tester) async {
    await tester.pumpWidget(_page(active: false));
    await mouseOver(tester, const Offset(10, 10));
    await tester.pump(const Duration(seconds: 5));
    expect(cursor(), SystemMouseCursors.basic);
  });

  testWidgets('turning it off shows a hidden pointer at once', (tester) async {
    await tester.pumpWidget(_page(active: true));
    await mouseOver(tester, const Offset(10, 10));
    await tester.pump(const Duration(seconds: 3));
    expect(cursor(), SystemMouseCursors.none);

    await tester.pumpWidget(_page(active: false));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.basic);
  });

  testWidgets('the page under it keeps its clicks and its own cursor', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(_page(active: true, onTap: () => taps++));
    final at = tester.getCenter(find.text('Page'));
    final gesture = await mouseOver(tester, at);
    // The link's own cursor, while the pointer is awake.
    expect(cursor(), SystemMouseCursors.click);

    await tester.pump(const Duration(seconds: 3));
    expect(cursor(), SystemMouseCursors.none);

    await gesture.down(at);
    await gesture.up();
    await tester.pump();
    expect(taps, 1);
    expect(cursor(), SystemMouseCursors.click);
  });

  testWidgets('disposing it leaves no timer behind', (tester) async {
    await tester.pumpWidget(_page(active: true));
    await mouseOver(tester, const Offset(10, 10));
    await tester.pumpWidget(const SizedBox());
    // The test binding fails a test that ends with a pending timer.
  });
}
