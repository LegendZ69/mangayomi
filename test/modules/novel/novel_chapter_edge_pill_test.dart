import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/widgets/novel_chapter_edge_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

final _theme = buildShioriTheme(
  brightness: Brightness.dark,
  colors: FlexColor.schemesList[2].dark,
  tintSurfaces: false,
  blendLevel: 10,
  density: ShioriDensity.phone,
);

/// The pill at the foot of a page, as the reader stacks it over its tap
/// zones (here one detector that counts the taps it gets).
Widget _host({
  required bool visible,
  required VoidCallback onTap,
  VoidCallback? onPageTap,
  String label = 'Chapter 13',
}) => MaterialApp(
  theme: _theme,
  home: Scaffold(
    body: Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onPageTap,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: NovelChapterEdgePill(
            visible: visible,
            alignment: Alignment.bottomCenter,
            icon: Symbols.skip_next_rounded,
            label: label,
            trailingIcon: Symbols.arrow_forward_rounded,
            tooltip: 'Next chapter',
            emphasized: true,
            onTap: onTap,
          ),
        ),
      ],
    ),
  ),
);

void main() {
  testWidgets('hidden, a tap at its place reaches the page, not the pill', (
    tester,
  ) async {
    var taps = 0;
    var pageTaps = 0;
    await tester.pumpWidget(
      _host(visible: false, onTap: () => taps++, onPageTap: () => pageTaps++),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(ShioriOverlayPill)));
    await tester.pumpAndSettle();
    expect(taps, 0);
    expect(pageTaps, 1);
  });

  testWidgets('shown, one tap calls it once and the page not at all', (
    tester,
  ) async {
    var taps = 0;
    var pageTaps = 0;
    await tester.pumpWidget(
      _host(visible: true, onTap: () => taps++, onPageTap: () => pageTaps++),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShioriOverlayPill));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(pageTaps, 0);
  });

  testWidgets('named by its tooltip, and a full target', (tester) async {
    await tester.pumpWidget(_host(visible: true, onTap: () {}));
    await tester.pumpAndSettle();
    // The pill keeps its tooltip out of the semantics tree and reads it as
    // its label instead, which is what a screen reader announces.
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && w.message == 'Next chapter',
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Next chapter'), findsOneWidget);
    expect(
      tester.getSize(find.byType(InkWell)).height,
      greaterThanOrEqualTo(ShioriDensity.phone.minTarget),
    );
  });

  testWidgets('a long chapter name stays on one line at 200 % on 320 px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      _host(
        visible: true,
        onTap: () {},
        label:
            'Volume 4 Chapter 128: The Very Long Name of a Chapter That Goes '
            'On and On',
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final text = tester.widget<Text>(find.textContaining('Volume 4'));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });
}
