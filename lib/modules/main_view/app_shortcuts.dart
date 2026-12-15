import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/modules/reader_common/key_bindings.dart';
import 'package:mangayomi/modules/widgets/keyboard_shortcuts_dialog.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/router/router.dart';

/// What a key does on the app's own screens (the library, a series' page,
/// Browse, Updates, History, Settings), on desktop. The readers and the
/// player have their own tables ([ReaderShortcut], [PlayerShortcut]).
enum AppShortcut {
  find,
  escape,
  back,
  refresh,
  selectAll,
  settings,
  showShortcuts,
}

/// The keys of each [AppShortcut], in the order the lists show them. Fixed
/// for now: Cmd on macOS where the other systems use Ctrl, and the
/// browsers' Back on each.
List<(AppShortcut, List<KeyCombo>)> appShortcutBindings({required bool macOS}) {
  KeyCombo primary(LogicalKeyboardKey key) =>
      KeyCombo(key, meta: macOS, control: !macOS);
  return [
    (
      AppShortcut.find,
      [
        primary(LogicalKeyboardKey.keyF),
        const KeyCombo(LogicalKeyboardKey.slash),
      ],
    ),
    (AppShortcut.escape, [const KeyCombo(LogicalKeyboardKey.escape)]),
    (
      AppShortcut.back,
      [
        macOS
            ? primary(LogicalKeyboardKey.bracketLeft)
            : const KeyCombo(LogicalKeyboardKey.arrowLeft, alt: true),
      ],
    ),
    (
      AppShortcut.refresh,
      [primary(LogicalKeyboardKey.keyR), const KeyCombo(LogicalKeyboardKey.f5)],
    ),
    (AppShortcut.selectAll, [primary(LogicalKeyboardKey.keyA)]),
    (AppShortcut.settings, [primary(LogicalKeyboardKey.comma)]),
    (
      AppShortcut.showShortcuts,
      [
        const KeyCombo(LogicalKeyboardKey.question),
        const KeyCombo(LogicalKeyboardKey.f1),
      ],
    ),
  ];
}

/// The shortcut [combo] triggers, if any. While [typing] in a text field
/// the keys belong to the field, all but Escape, which leaves a search.
AppShortcut? appShortcutFor(
  KeyCombo combo, {
  required bool macOS,
  required bool typing,
}) {
  // ? is ⇧ / on most layouts, and reported as the slash with Shift held, or
  // as ? itself with the Shift that typed it still held, which the readers
  // take too.
  if ((combo.key == LogicalKeyboardKey.slash ||
          combo.key == LogicalKeyboardKey.question) &&
      combo.shift &&
      !combo.control &&
      !combo.alt &&
      !combo.meta) {
    combo = const KeyCombo(LogicalKeyboardKey.question);
  }
  for (final (shortcut, keys) in appShortcutBindings(macOS: macOS)) {
    if (!keys.contains(combo)) continue;
    if (typing && shortcut != AppShortcut.escape) return null;
    return shortcut;
  }
  return null;
}

/// How [combo] reads on a key cap: the macOS signs there, as on its menus.
String _keyCap(KeyCombo combo, {required bool macOS}) => [
  if (combo.control) macOS ? '⌃' : 'Ctrl',
  if (combo.shift) '⇧',
  if (combo.alt) macOS ? '⌥' : 'Alt',
  if (combo.meta) '⌘',
  KeyCombo(combo.key).label,
].join(' ');

/// The key caps of every shortcut, for the lists.
List<(AppShortcut, List<String>)> appShortcutKeys({required bool macOS}) => [
  for (final (shortcut, keys) in appShortcutBindings(macOS: macOS))
    (shortcut, [for (final key in keys) _keyCap(key, macOS: macOS)]),
];

/// What [shortcut] does, in the app's language.
String appShortcutLabel(
  AppShortcut shortcut,
  AppLocalizations l10n,
  MaterialLocalizations material,
) => switch (shortcut) {
  AppShortcut.find => l10n.shortcut_find,
  AppShortcut.escape => l10n.shortcut_close,
  AppShortcut.back => l10n.go_back,
  AppShortcut.refresh => l10n.refresh,
  AppShortcut.selectAll => material.selectAllButtonLabel,
  AppShortcut.settings => l10n.settings,
  AppShortcut.showShortcuts => l10n.shortcut_show,
};

/// The app's shortcuts with their labels and keys, as the lists show them.
List<(String, List<String>)> appShortcutRows(BuildContext context) {
  final macOS = defaultTargetPlatform == TargetPlatform.macOS;
  final l10n = context.l10n;
  final material = MaterialLocalizations.of(context);
  return [
    for (final (shortcut, keys) in appShortcutKeys(macOS: macOS))
      (appShortcutLabel(shortcut, l10n, material), keys),
  ];
}

/// Lists the app's shortcuts in a dialog, as ? and F1 do in the readers.
Future<void> showAppShortcuts(BuildContext context) =>
    showKeyboardShortcuts(context, appShortcutRows(context));

/// A shortcut as it was pressed. The count makes each press a new value, so
/// pressing the same key twice reaches the screens twice.
typedef AppShortcutEvent = ({AppShortcut shortcut, int seq});

/// The last shortcut a screen should answer; set by `AppShortcutsHandler`.
class AppShortcutNotifier extends Notifier<AppShortcutEvent?> {
  int _seq = 0;

  @override
  AppShortcutEvent? build() => null;

  void fire(AppShortcut shortcut) => state = (shortcut: shortcut, seq: ++_seq);
}

final appShortcutProvider =
    NotifierProvider<AppShortcutNotifier, AppShortcutEvent?>(
      AppShortcutNotifier.new,
    );

/// A focus node that takes every key while it has focus, such as the one
/// that waits for a key to rebind: the app's shortcuts stand aside.
class KeyCaptureFocusNode extends FocusNode {
  KeyCaptureFocusNode({super.debugLabel});
}

/// Whether the page at [context] is the one on screen. Every tab of the
/// shell stays mounted under the pages pushed over it, so a tab also needs
/// the location to be its [shellRoute]; a page of its own only needs to be
/// the top of its navigator (no dialog, sheet or other page over it).
bool isPageOnShow(BuildContext context, WidgetRef ref, {String? shellRoute}) {
  if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
  if (shellRoute == null) return true;
  final location = ref.read(routerCurrentLocationStateProvider);
  return location != null && Uri.parse(location).path == shellRoute;
}

/// Calls [onShortcut] with each shortcut pressed while the page at
/// [context] is on screen. Call it from the page's build.
void listenAppShortcuts(
  BuildContext context,
  WidgetRef ref,
  void Function(AppShortcut shortcut) onShortcut, {
  String? shellRoute,
}) {
  ref.listen(appShortcutProvider, (_, event) {
    if (event == null || !context.mounted) return;
    if (!isPageOnShow(context, ref, shellRoute: shellRoute)) return;
    onShortcut(event.shortcut);
  });
}
