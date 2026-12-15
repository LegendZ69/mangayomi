import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_header_action.dart';
import 'package:mangayomi/modules/widgets/cover_hero.dart';
import 'package:shiori/shiori.dart';

final _theme = buildShioriTheme(
  brightness: Brightness.light,
  colors: FlexColor.schemesList[2].light,
  tintSurfaces: false,
  blendLevel: 10,
  density: ShioriDensity.phone,
);

Widget _host(Widget child) => MaterialApp(
  theme: _theme,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  final colors = _theme.extension<ShioriTokens>()!.color;

  testWidgets('an active action is the legible accent, its icon filled', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        DetailHeaderAction(
          icon: Symbols.favorite_rounded,
          label: 'In library',
          active: true,
          onPressed: () {},
        ),
      ),
    );
    final icon = tester.widget<Icon>(find.byType(Icon));
    expect(icon.color, colors.accentInk);
    expect(icon.fill, 1);
    expect(
      tester.widget<Text>(find.text('In library')).style!.color,
      colors.accentInk,
    );
  });

  testWidgets('an inactive action is muted, and a full target', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        DetailHeaderAction(
          icon: Symbols.favorite_rounded,
          label: 'Add to library',
          onPressed: () => taps++,
        ),
      ),
    );
    expect(tester.widget<Icon>(find.byType(Icon)).color, colors.fgMuted);
    expect(
      tester.getSize(find.byType(InkWell)).height,
      greaterThanOrEqualTo(ShioriDensity.phone.minTarget),
    );
    await tester.tap(find.text('Add to library'));
    expect(taps, 1);
  });

  testWidgets('a long press runs its own action, not the tap', (tester) async {
    var taps = 0, longPresses = 0;
    await tester.pumpWidget(
      _host(
        DetailHeaderAction(
          icon: Symbols.favorite_rounded,
          label: 'In library',
          active: true,
          onPressed: () => taps++,
          onLongPress: () => longPresses++,
        ),
      ),
    );
    await tester.longPress(find.text('In library'));
    expect((taps, longPresses), (0, 1));
    await tester.tap(find.text('In library'));
    expect((taps, longPresses), (1, 1));
  });

  testWidgets('a right click runs the long-press action, not the tap', (
    tester,
  ) async {
    var taps = 0, longPresses = 0;
    await tester.pumpWidget(
      _host(
        DetailHeaderAction(
          icon: Symbols.favorite_rounded,
          label: 'Reading',
          active: true,
          onPressed: () => taps++,
          onLongPress: () => longPresses++,
        ),
      ),
    );
    await tester.tap(find.text('Reading'), buttons: kSecondaryButton);
    await tester.pump();
    expect((taps, longPresses), (0, 1));
  });

  testWidgets('the whole list of categories is the tooltip', (tester) async {
    await tester.pumpWidget(
      _host(
        DetailHeaderAction(
          icon: Symbols.favorite_rounded,
          label: 'Reading +2',
          tooltip: 'In library: Reading, Favourites, To buy',
          active: true,
          onPressed: () {},
          onLongPress: () {},
        ),
      ),
    );
    expect(
      find.byTooltip('In library: Reading, Favourites, To buy'),
      findsOneWidget,
    );
  });

  testWidgets('a screen reader hears the categories and the library', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(
        DetailHeaderAction(
          icon: Symbols.favorite_rounded,
          label: 'Reading',
          tooltip: 'In library: Reading',
          active: true,
          onPressed: () {},
          onLongPress: () {},
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byType(InkWell)),
      isSemantics(
        label: 'Reading',
        tooltip: 'In library: Reading',
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('a long press still opens the picker under a tooltip', (
    tester,
  ) async {
    var longPresses = 0;
    await tester.pumpWidget(
      _host(
        DetailHeaderAction(
          icon: Symbols.favorite_rounded,
          label: 'Reading +2',
          tooltip: 'In library: Reading, Favourites, To buy',
          active: true,
          onPressed: () {},
          onLongPress: () => longPresses++,
        ),
      ),
    );
    await tester.longPress(find.text('Reading +2'));
    await tester.pumpAndSettle();
    expect(longPresses, 1);
  });

  testWidgets('a long category name stays on two lines at 200 %', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 72,
                child: DetailHeaderAction(
                  icon: Symbols.favorite_rounded,
                  label: 'Completed and waiting for the next season +3',
                  active: true,
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final text = tester.widget<Text>(
      find.text('Completed and waiting for the next season +3'),
    );
    expect(text.maxLines, 2);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  test('both ends of the cover flight agree on the tag', () {
    expect(coverHeroTag(7), coverHeroTag(7));
    expect(coverHeroTag(7), isNot(coverHeroTag(8)));
  });
}
