import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/widgets/base_library_tab_screen.dart';
import 'package:mangayomi/modules/library/widgets/search_text_form_field.dart';
import 'package:mangayomi/modules/main_view/app_shortcuts.dart';
import 'package:mangayomi/modules/main_view/providers/tv_mode_provider.dart';
import 'package:mangayomi/modules/main_view/widgets/app_shortcuts_handler.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/more/settings/keyboard_shortcuts/keyboard_shortcuts_screen.dart';
import 'package:mangayomi/modules/more/settings/player/providers/player_state_provider.dart';
import 'package:mangayomi/modules/reader_common/key_bindings.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/router/router.dart';
import 'package:re_editor/re_editor.dart';
import 'package:shiori/shiori.dart';

/// Stands in for the router's location: tests move by setting it.
class _Location extends RouterCurrentLocationState {
  @override
  String? build() {
    // As the real one: the location outlives its readers.
    ref.keepAlive();
    return '/';
  }

  void go(String location) => state = location;
}

class _FakeHideItems extends HideItemsState {
  @override
  List<String> build() => [];
}

class _FakeAnimeOnlyTvMode extends AnimeOnlyTvMode {
  @override
  bool build() => false;
}

/// Keeps the bindings in memory: the real notifier writes to Isar.
class _FakeKeyBindings extends KeyBindingsState {
  @override
  KeyBindings build() => {...defaultKeyBindings};

  @override
  void set(Enum action, List<KeyCombo> keys) =>
      state = {...state, action: keys};
}

class _FakeSkipIntro extends DefaultSkipIntroLengthState {
  @override
  int build() => 85;
}

class _TabsHost extends ConsumerStatefulWidget {
  const _TabsHost();

  @override
  ConsumerState<_TabsHost> createState() => _TabsHostState();
}

class _TabsHostState extends BaseLibraryTabScreenState<_TabsHost> {
  int refreshes = 0;

  @override
  String get title => 'Tabs';

  @override
  void onRefreshShortcut() => refreshes++;

  @override
  Widget buildTab(ItemType type) => Text('content-${type.name}');
}

final _theme = buildShioriTheme(
  brightness: Brightness.dark,
  colors: FlexColor.schemesList[2].dark,
  tintSurfaces: false,
  blendLevel: 10,
  density: ShioriDensity.desktop,
);

void main() {
  group('appShortcutFor', () {
    AppShortcut? on(
      KeyCombo combo, {
      bool macOS = false,
      bool typing = false,
    }) => appShortcutFor(combo, macOS: macOS, typing: typing);
    const f = LogicalKeyboardKey.keyF;

    test('Find is Cmd+F on macOS and Ctrl+F elsewhere', () {
      expect(on(const KeyCombo(f, meta: true), macOS: true), AppShortcut.find);
      expect(on(const KeyCombo(f, control: true), macOS: true), isNull);
      expect(on(const KeyCombo(f, control: true)), AppShortcut.find);
      expect(on(const KeyCombo(f, meta: true)), isNull);
      // F alone stays the reader's full screen, never the app's.
      expect(on(const KeyCombo(f)), isNull);
    });

    test('/ finds and ? lists the keys, only when not typing', () {
      const slash = KeyCombo(LogicalKeyboardKey.slash);
      expect(on(slash), AppShortcut.find);
      expect(on(slash, typing: true), isNull);
      const question = KeyCombo(LogicalKeyboardKey.slash, shift: true);
      expect(on(question), AppShortcut.showShortcuts);
      expect(on(question, typing: true), isNull);
      expect(
        on(const KeyCombo(LogicalKeyboardKey.question, shift: true)),
        AppShortcut.showShortcuts,
      );
      expect(
        on(const KeyCombo(LogicalKeyboardKey.f1)),
        AppShortcut.showShortcuts,
      );
    });

    test('Back is Cmd+[ on macOS and Alt+Left elsewhere', () {
      const bracket = KeyCombo(LogicalKeyboardKey.bracketLeft, meta: true);
      const altLeft = KeyCombo(LogicalKeyboardKey.arrowLeft, alt: true);
      expect(on(bracket, macOS: true), AppShortcut.back);
      expect(on(altLeft, macOS: true), isNull);
      expect(on(altLeft), AppShortcut.back);
      expect(on(const KeyCombo(LogicalKeyboardKey.arrowLeft)), isNull);
    });

    test('refresh, select all and Settings', () {
      expect(
        on(const KeyCombo(LogicalKeyboardKey.keyR, control: true)),
        AppShortcut.refresh,
      );
      expect(on(const KeyCombo(LogicalKeyboardKey.f5)), AppShortcut.refresh);
      expect(
        on(const KeyCombo(LogicalKeyboardKey.keyA, meta: true), macOS: true),
        AppShortcut.selectAll,
      );
      expect(
        on(const KeyCombo(LogicalKeyboardKey.comma, control: true)),
        AppShortcut.settings,
      );
    });

    test('while typing only Esc is the app\'s', () {
      expect(
        on(const KeyCombo(LogicalKeyboardKey.escape), typing: true),
        AppShortcut.escape,
      );
      for (final combo in const [
        KeyCombo(LogicalKeyboardKey.keyF, control: true),
        KeyCombo(LogicalKeyboardKey.keyA, control: true),
        KeyCombo(LogicalKeyboardKey.keyR, control: true),
        KeyCombo(LogicalKeyboardKey.arrowLeft, alt: true),
        KeyCombo(LogicalKeyboardKey.f5),
      ]) {
        expect(on(combo, typing: true), isNull, reason: combo.label);
      }
    });
  });

  test('the lists show the platform\'s key caps', () {
    Map<AppShortcut, List<String>> keys(bool macOS) => Map.fromEntries(
      appShortcutKeys(macOS: macOS).map((e) => MapEntry(e.$1, e.$2)),
    );
    final mac = keys(true);
    expect(mac[AppShortcut.find], ['⌘ F', '/']);
    expect(mac[AppShortcut.back], ['⌘ [']);
    expect(mac[AppShortcut.settings], ['⌘ ,']);
    expect(mac[AppShortcut.showShortcuts], ['?', 'F1']);
    final other = keys(false);
    expect(other[AppShortcut.find], ['Ctrl F', '/']);
    expect(other[AppShortcut.back], ['Alt ←']);
    expect(other[AppShortcut.refresh], ['Ctrl R', 'F5']);
    expect(other[AppShortcut.escape], ['Esc']);
    // Every shortcut is listed, in the enum's order.
    expect(mac.keys, AppShortcut.values);
  });

  group('AppShortcutsHandler', () {
    late ProviderContainer container;
    late GoRouter router;
    late List<AppShortcut> fired;

    Future<void> pump(
      WidgetTester tester, {
      bool enabled = true,
      Widget home = const Text('home'),
    }) async {
      container = ProviderContainer(
        overrides: [
          routerCurrentLocationStateProvider.overrideWith(_Location.new),
          keyBindingsStateProvider.overrideWith(_FakeKeyBindings.new),
          defaultSkipIntroLengthStateProvider.overrideWith(_FakeSkipIntro.new),
        ],
      );
      addTearDown(container.dispose);
      fired = [];
      container.listen(
        appShortcutProvider,
        (_, event) => fired.add(event!.shortcut),
      );
      router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(body: home),
          ),
          GoRoute(
            path: '/other',
            builder: (_, _) => const Scaffold(body: Text('other')),
          ),
          GoRoute(
            path: '/settings',
            builder: (_, _) => const Scaffold(body: Text('settings page')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            theme: _theme,
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => AppShortcutsHandler(
              router: router,
              enabled: enabled,
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      LogicalKeyboardKey? holding,
    }) async {
      if (holding != null) await tester.sendKeyDownEvent(holding);
      await tester.sendKeyEvent(key);
      if (holding != null) await tester.sendKeyUpEvent(holding);
      await tester.pumpAndSettle();
    }

    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) =>
        press(tester, key, holding: LogicalKeyboardKey.controlLeft);

    testWidgets('Ctrl+F asks the screen on show to search', (tester) async {
      await pump(tester);
      await ctrl(tester, LogicalKeyboardKey.keyF);
      await press(tester, LogicalKeyboardKey.slash);
      await press(tester, LogicalKeyboardKey.f5);
      expect(fired, [AppShortcut.find, AppShortcut.find, AppShortcut.refresh]);
    });

    testWidgets('Cmd+F on macOS', (tester) async {
      await pump(tester);
      await press(
        tester,
        LogicalKeyboardKey.keyF,
        holding: LogicalKeyboardKey.metaLeft,
      );
      await ctrl(tester, LogicalKeyboardKey.keyF);
      expect(fired, [AppShortcut.find]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a dialog keeps its keys, and Esc closes it', (tester) async {
      await pump(tester);
      showDialog<void>(
        context: router.routerDelegate.navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(content: Text('a dialog')),
      );
      await tester.pumpAndSettle();
      await ctrl(tester, LogicalKeyboardKey.keyF);
      await press(tester, LogicalKeyboardKey.escape);
      expect(fired, isEmpty);
      expect(find.text('a dialog'), findsNothing);
    });

    testWidgets('the readers keep their own keys', (tester) async {
      await pump(tester);
      (container.read(routerCurrentLocationStateProvider.notifier) as _Location)
          .go('/mangaReaderView');
      await ctrl(tester, LogicalKeyboardKey.keyF);
      await press(tester, LogicalKeyboardKey.escape);
      expect(fired, isEmpty);
    });

    testWidgets('nothing while the app is covered', (tester) async {
      await pump(tester, enabled: false);
      await ctrl(tester, LogicalKeyboardKey.keyF);
      await press(tester, LogicalKeyboardKey.escape);
      expect(fired, isEmpty);
    });

    testWidgets('a text field keeps its keys but Esc', (tester) async {
      await pump(tester, home: const TextField());
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.slash);
      await ctrl(tester, LogicalKeyboardKey.keyF);
      await ctrl(tester, LogicalKeyboardKey.keyA);
      expect(fired, isEmpty);
      await press(tester, LogicalKeyboardKey.escape);
      expect(fired, [AppShortcut.escape]);
    });

    testWidgets('so does the code editor, which has no EditableText', (
      tester,
    ) async {
      final controller = CodeLineEditingController.fromText('code');
      addTearDown(controller.dispose);
      // Focused on its own (autofocus), as on the extension's code page.
      await pump(tester, home: CodeEditor(controller: controller));
      await press(tester, LogicalKeyboardKey.slash);
      await press(
        tester,
        LogicalKeyboardKey.slash,
        holding: LogicalKeyboardKey.shiftLeft,
      );
      await press(
        tester,
        LogicalKeyboardKey.arrowLeft,
        holding: LogicalKeyboardKey.altLeft,
      );
      expect(fired, isEmpty);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('a key being rebound is not the app\'s', (tester) async {
      final capture = KeyCaptureFocusNode();
      addTearDown(capture.dispose);
      await pump(
        tester,
        home: Focus(
          focusNode: capture,
          onKeyEvent: (_, _) => KeyEventResult.handled,
          child: const SizedBox.expand(),
        ),
      );
      capture.requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.f1);
      await ctrl(tester, LogicalKeyboardKey.keyF);
      expect(fired, isEmpty);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('select all only while selecting', (tester) async {
      await pump(tester);
      await ctrl(tester, LogicalKeyboardKey.keyA);
      expect(fired, isEmpty);
      // Watched by the screens while they select.
      container.listen(isLongPressedStateProvider, (_, _) {});
      container.read(isLongPressedStateProvider.notifier).update(true);
      await ctrl(tester, LogicalKeyboardKey.keyA);
      expect(fired, [AppShortcut.selectAll]);
    });

    testWidgets('Alt+Left goes back, Ctrl+comma opens Settings', (
      tester,
    ) async {
      await pump(tester);
      router.push('/other');
      await tester.pumpAndSettle();
      expect(find.text('other'), findsOneWidget);
      await press(
        tester,
        LogicalKeyboardKey.arrowLeft,
        holding: LogicalKeyboardKey.altLeft,
      );
      expect(find.text('home'), findsOneWidget);
      // Nowhere further back: nothing happens.
      await press(
        tester,
        LogicalKeyboardKey.arrowLeft,
        holding: LogicalKeyboardKey.altLeft,
      );
      expect(find.text('home'), findsOneWidget);
      await ctrl(tester, LogicalKeyboardKey.comma);
      expect(find.text('settings page'), findsOneWidget);
      expect(fired, isEmpty);
    });

    testWidgets('a key bound in Settings stays there, then is the app\'s', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester, home: const KeyboardShortcutsScreen());
      // The app's keys are listed, fixed, after the reader's and player's.
      expect(find.text('Search this screen'), findsOneWidget);
      await tester.tap(find.text('Play or pause'));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.f1);
      expect(find.byType(Dialog), findsNothing);
      expect(
        container.read(keyBindingsStateProvider)[PlayerShortcut.playPause],
        [const KeyCombo(LogicalKeyboardKey.f1)],
      );
      await press(tester, LogicalKeyboardKey.f1);
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('F1 lists the keys', (tester) async {
      await pump(tester);
      await press(tester, LogicalKeyboardKey.f1);
      expect(find.text('Search this screen'), findsOneWidget);
      expect(find.text('Ctrl F'), findsOneWidget);
      // A second F1 finds the list already open.
      await press(tester, LogicalKeyboardKey.f1);
      expect(find.text('Search this screen'), findsOneWidget);
    });
  });

  testWidgets('a tab answers only while its route is the location', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        routerCurrentLocationStateProvider.overrideWith(_Location.new),
      ],
    );
    addTearDown(container.dispose);
    final heard = <AppShortcut>[];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              listenAppShortcuts(
                context,
                ref,
                heard.add,
                shellRoute: '/MangaLibrary',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    final location = container.read(
      routerCurrentLocationStateProvider.notifier,
    ) as _Location;
    final shortcuts = container.read(appShortcutProvider.notifier);
    shortcuts.fire(AppShortcut.find);
    location.go('/MangaLibrary');
    shortcuts.fire(AppShortcut.find);
    // The same key twice reaches the screen twice.
    shortcuts.fire(AppShortcut.find);
    location.go('/manga-reader/detail');
    shortcuts.fire(AppShortcut.escape);
    expect(heard, [AppShortcut.find, AppShortcut.find]);
  });

  testWidgets('Updates and History open and close their search', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hideItemsStateProvider.overrideWith(_FakeHideItems.new),
          animeOnlyTvModeProvider.overrideWith(_FakeAnimeOnlyTvMode.new),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const _TabsHost(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final shortcuts = ProviderScope.containerOf(
      tester.element(find.byType(_TabsHost)),
    ).read(appShortcutProvider.notifier);
    final state = tester.state<_TabsHostState>(find.byType(_TabsHost));

    shortcuts.fire(AppShortcut.find);
    await tester.pumpAndSettle();
    expect(find.byType(SeachFormTextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'query');

    shortcuts.fire(AppShortcut.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SeachFormTextField), findsNothing);
    expect(state.textEditingController.text, isEmpty);

    shortcuts.fire(AppShortcut.refresh);
    expect(state.refreshes, 1);
  });
}
