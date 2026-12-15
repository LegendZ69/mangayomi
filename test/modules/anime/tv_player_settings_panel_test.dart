import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/widgets/tv_player_settings_panel.dart';
import 'package:mangayomi/modules/more/settings/player/providers/player_decoder_state_provider.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shiori/shiori.dart';

class _FakePlayer extends Fake implements Player {}

void main() {
  Future<FocusNode> pumpPanel(
    WidgetTester tester, {
    bool shadersAvailable = true,
  }) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final header = FocusNode();
    addTearDown(header.dispose);
    final speed = ValueNotifier(1.0);
    addTearDown(speed.dispose);
    final shader = ValueNotifier('');
    addTearDown(shader.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildShioriTheme(
            brightness: Brightness.dark,
            colors: FlexColor.schemesList[2].dark,
            tintSurfaces: false,
            blendLevel: 10,
            density: ShioriDensity.tv,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: TvPlayerSettingsPanel(
                player: _FakePlayer(),
                speedListenable: speed,
                onSetSpeed: (s) => speed.value = s,
                selectedShaderListenable: shader,
                qualityOptions: () => [],
                subtitleOptions: () => [],
                audioOptions: () => [],
                headerFocusNode: header,
                onExitLeft: () {},
                onClose: () {},
                shadersAvailable: shadersAvailable,
              ),
            ),
          ),
        ),
      ),
    );
    // The player focuses the header as the panel opens.
    header.requestFocus();
    await tester.pumpAndSettle();
    return header;
  }

  /// Whether the focused node is the row that reads [label].
  bool focusedOn(String label) {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    var found = false;
    void visit(Element element) {
      final widget = element.widget;
      if (widget is Text && widget.data == label) found = true;
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return found;
  }

  testWidgets('opening a category puts the focus on its first option', (
    tester,
  ) async {
    await pumpPanel(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focusedOn('Playback speed'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    // Not the header's back arrow, which one more Select would have pressed.
    expect(focusedOn('0.25×'), isTrue);

    // Back (the remote's) returns to the category it came from.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('0.25×'), findsNothing);
    expect(focusedOn('Playback speed'), isTrue);
  });

  testWidgets('no Shaders without the mpv config that receives them', (
    tester,
  ) async {
    await pumpPanel(tester, shadersAvailable: false);
    expect(find.text('Quality'), findsOneWidget);
    expect(find.text('Shaders'), findsNothing);
  });

  test('the decoders offered on Android are those mpv has there', () {
    final ids = [for (final d in tvDecoderChoices('android')) d.$1];
    expect(ids, containsAll(['auto', 'mediacodec', 'mediacodec-copy', 'no']));
    expect(ids, isNot(contains('videotoolbox')));
    expect(ids, isNot(contains('d3d11va')));
    // Each one is kept as chosen at the next start rather than replaced.
    for (final id in ids) {
      expect(
        hwdecs[id]!.any((os) => os == 'all' || os == 'android'),
        isTrue,
        reason: id,
      );
    }
  });
}
