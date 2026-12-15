import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/extension_server_state.dart';
import 'package:path/path.dart' as path;
import 'package:shiori/shiori.dart';

/// Shiori settings group for the desktop extension server: whether it runs,
/// where it comes from, and the Restart, Stop and Start that apply a server
/// file replaced by hand.
class DesktopRuntimeGroup extends StatelessWidget {
  const DesktopRuntimeGroup({
    super.key,
    required this.status,
    required this.busy,
    required this.onRestart,
    required this.onToggle,
  });

  final ExtensionServerStatus status;

  /// A start, stop or restart is under way.
  final bool busy;
  final VoidCallback onRestart;

  /// Stops a running server, starts a stopped one.
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = context.shiori.color;
    final port = status.port;

    return ShioriSettingsGroup(
      title: l10n.runtime_status,
      children: [
        ShioriSettingRow(
          title: status.running && port != null
              ? l10n.extension_server_running_on_port(port)
              : (status.running
                    ? l10n.running
                    : l10n.extension_server_not_running),
          subtitle: _note(context),
          trailing: busy
              ? const ShioriLoading.inline()
              : Icon(
                  status.running
                      ? Symbols.check_circle_rounded
                      : Symbols.error_rounded,
                  fill: 1,
                  color: status.running
                      ? c.completed.foreground
                      : c.offline.foreground,
                ),
        ),
        // Not for a server the app did not start: Restart would start the
        // configured file beside it and put that one's address in place of
        // the address the user entered for theirs.
        if (status.canStop)
          ShioriSettingRow(
            icon: Symbols.restart_alt_rounded,
            title: l10n.restart_server,
            enabled: !busy,
            onTap: onRestart,
          ),
        // Only what the app started is the app's to stop.
        if (!status.running || status.canStop)
          ShioriSettingRow(
            icon: status.running
                ? Symbols.stop_circle_rounded
                : Symbols.play_circle_rounded,
            title: status.running ? l10n.stop_server : l10n.start_server,
            enabled: !busy,
            onTap: onToggle,
          ),
      ],
    );
  }

  String? _note(BuildContext context) {
    final l10n = context.l10n;
    switch (status.note) {
      case ExtensionServerNote.none:
        return null;
      case ExtensionServerNote.jarChanged:
        return l10n.extension_server_jar_changed;
      case ExtensionServerNote.leftover:
        return l10n.extension_server_leftover;
      case ExtensionServerNote.external:
        return l10n.extension_server_external;
      case ExtensionServerNote.startedAt:
        final startedAt = status.startedAt;
        final jarPath = status.jarPath;
        if (startedAt == null || jarPath == null) return null;
        return l10n.extension_server_started_at(
          TimeOfDay.fromDateTime(startedAt).format(context),
          path.basename(jarPath),
        );
    }
  }
}
