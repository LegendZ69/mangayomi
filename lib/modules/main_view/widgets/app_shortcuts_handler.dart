import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/main_view/app_shortcuts.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/reader_common/key_bindings.dart';
import 'package:mangayomi/router/router.dart';
import 'package:re_editor/re_editor.dart' show CodeEditor;

/// The routes with a keyboard table of their own.
const _readerRoutes = {
  '/mangaReaderView',
  '/animePlayerView',
  '/novelReaderView',
};

/// Answers the app's keyboard shortcuts ([AppShortcut]) on desktop: goes
/// back, opens Settings and lists the keys itself, and hands the rest to the
/// screen on show through [appShortcutProvider].
///
/// A [HardwareKeyboard] handler rather than [Shortcuts]: those only hear
/// the keys while something under them has focus, which a window just
/// opened or clicked on often has not, and every tab of the shell stays
/// mounted, so it is the route, not the focus, that says which screen a key
/// is for.
class AppShortcutsHandler extends ConsumerStatefulWidget {
  const AppShortcutsHandler({
    super.key,
    required this.router,
    required this.enabled,
    required this.child,
  });

  final GoRouter router;

  /// False while something covers the app (the first run, the lock screen).
  final bool enabled;
  final Widget child;

  @override
  ConsumerState<AppShortcutsHandler> createState() =>
      _AppShortcutsHandlerState();
}

class _AppShortcutsHandlerState extends ConsumerState<AppShortcutsHandler> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (!widget.enabled || event is! KeyDownEvent || event.synthesized) {
      return false;
    }
    final combo = KeyCombo.pressed(event.logicalKey);
    if (combo.isModifier) return false;
    final focus = FocusManager.instance.primaryFocus;
    if (focus is KeyCaptureFocusNode) return false;
    final shortcut = appShortcutFor(
      combo,
      macOS: defaultTargetPlatform == TargetPlatform.macOS,
      typing: _isTyping(focus),
    );
    if (shortcut == null) return false;
    final location = ref.read(routerCurrentLocationStateProvider);
    final path = location == null ? null : Uri.parse(location).path;
    if (_readerRoutes.contains(path)) return false;
    // A dialog or a sheet keeps its keys, Esc first of all.
    if (_popupOnTop(focus)) return false;
    // So does an open menu, which Esc closes.
    final focusContext = focus?.context;
    if (shortcut == AppShortcut.escape &&
        focusContext != null &&
        (MenuController.maybeOf(focusContext)?.isOpen ?? false)) {
      return false;
    }
    switch (shortcut) {
      case AppShortcut.back:
        // As the mouse's back button does (MouseBackButtonHandler).
        if (!widget.router.canPop()) return false;
        unawaited(widget.router.routerDelegate.popRoute());
      case AppShortcut.settings:
        if (path != '/settings') unawaited(widget.router.push('/settings'));
      case AppShortcut.showShortcuts:
        final navigatorContext =
            widget.router.routerDelegate.navigatorKey.currentContext;
        if (navigatorContext == null) return false;
        unawaited(showAppShortcuts(navigatorContext));
      case AppShortcut.selectAll:
        if (!ref.read(isLongPressedStateProvider)) return false;
        ref.read(appShortcutProvider.notifier).fire(shortcut);
      case AppShortcut.find || AppShortcut.escape || AppShortcut.refresh:
        ref.read(appShortcutProvider.notifier).fire(shortcut);
    }
    // Esc goes on to whatever else answers it (the default DismissIntent).
    return shortcut != AppShortcut.escape;
  }

  /// Whether the keys are going to a text field. The extensions' code
  /// editor (re_editor) types without an EditableText, and a / or ? taken
  /// there never reached the code.
  bool _isTyping(FocusNode? focus) {
    final focusContext = focus?.context;
    if (focusContext == null) return false;
    return focusContext.findAncestorStateOfType<EditableTextState>() != null ||
        focusContext.findAncestorWidgetOfExactType<CodeEditor>() != null;
  }

  /// Whether a dialog, a sheet or a menu route is on top, in the root
  /// navigator or in the one holding the focus (a sheet opened from a tab).
  bool _popupOnTop(FocusNode? focus) {
    final focusContext = focus?.context;
    final navigators = {
      widget.router.routerDelegate.navigatorKey.currentState,
      if (focusContext != null && focusContext.mounted)
        Navigator.maybeOf(focusContext),
    }.nonNulls;
    for (final navigator in navigators) {
      Route<dynamic>? top;
      // Peeks at the top route: the predicate holds at once, nothing pops.
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      if (top is PopupRoute) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
