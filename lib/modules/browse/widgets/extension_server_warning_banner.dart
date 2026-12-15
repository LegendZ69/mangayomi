import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/modules/more/settings/browse/providers/browse_state_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/m_extension_server.dart';
import 'package:mangayomi/utils/platform_utils.dart';

/// Starts the desktop extension server from a button, says so when it did
/// not come up, and returns whether it answers.
///
/// The start runs on the app's container, not the widget's ref: it saves the
/// new address when the server is up, by which time the button may be gone.
Future<bool> startExtensionServer(BuildContext context) async {
  final l10n = context.l10n;
  final server = MExtensionServerPlatform(
    ProviderScope.containerOf(context, listen: false),
  );
  await server.startServer();
  final running =
      MExtensionServerPlatform.phase.value == ExtensionServerPhase.running;
  if (!running) {
    botToast(
      l10n.extension_server_start_failed,
      tone: ShioriToastTone.error,
      second: 5,
    );
  }
  return running;
}

/// Says, on desktop, that Mihon extensions need the extension server, and
/// leads to it; in the offline tone, the one for "something is missing".
/// With the files in place it says instead that the server is not running,
/// and starts it.
class ExtensionServerWarningBanner extends ConsumerWidget {
  const ExtensionServerWarningBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isDesktop) return const SizedBox.shrink();

    final installedAsync = ref.watch(isExtensionServerInstalledStreamProvider);

    return installedAsync.when(
      data: (isInstalled) {
        final l10n = context.l10n;
        if (!isInstalled) {
          return _Banner(
            message: l10n.extension_server_intro_with_jre,
            action: ShioriButton(
              icon: Symbols.download_rounded,
              label: l10n.download,
              onPressed: () => context.push('/extensionServer'),
            ),
          );
        }
        return ValueListenableBuilder<ExtensionServerPhase>(
          valueListenable: MExtensionServerPlatform.phase,
          builder: (context, phase, _) {
            // Only once it is known to be down: not before the launch has
            // tried, and not while a start is waiting for the JVM.
            if (phase != ExtensionServerPhase.stopped) {
              return const SizedBox.shrink();
            }
            return _Banner(
              message: l10n.extension_server_not_running_banner,
              action: ShioriButton(
                icon: Symbols.play_arrow_rounded,
                label: l10n.start_server,
                onPressed: () => startExtensionServer(context),
              ),
            );
          },
        );
      },
      error: (error, stackTrace) => const SizedBox.shrink(),
      loading: () => const SizedBox.shrink(),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.message, required this.action});

  final String message;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tokens = context.shiori;
    final tone = tokens.color.offline;
    return Container(
      margin: const EdgeInsets.symmetric(
        horizontal: ShioriSpace.s12,
        vertical: ShioriSpace.s8,
      ),
      padding: const EdgeInsets.all(ShioriSpace.s12),
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(ShioriShape.card),
      ),
      child: Row(
        spacing: ShioriSpace.s12,
        children: [
          Icon(
            Symbols.warning_rounded,
            fill: 1,
            color: tone.foreground,
            size: tokens.scaled(24),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: ShioriSpace.s4,
              children: [
                Text(
                  l10n.android_proxy_server_mihon,
                  style: tokens.text.row.copyWith(
                    color: tokens.color.fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(message, style: tokens.caption),
              ],
            ),
          ),
          action,
        ],
      ),
    );
  }
}

/// Tells [builder] whether the desktop extension server is down, asking it
/// once when shown: a Mihon source that just failed is the moment to find
/// out, and the server may have died since anyone last looked.
class ExtensionServerDownBuilder extends StatefulWidget {
  const ExtensionServerDownBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, bool serverDown) builder;

  @override
  State<ExtensionServerDownBuilder> createState() =>
      _ExtensionServerDownBuilderState();
}

class _ExtensionServerDownBuilderState
    extends State<ExtensionServerDownBuilder> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      MExtensionServerPlatform(
        ProviderScope.containerOf(context, listen: false),
      ).refreshPhase();
    });
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<ExtensionServerPhase>(
        valueListenable: MExtensionServerPlatform.phase,
        builder: (context, phase, _) =>
            widget.builder(context, phase == ExtensionServerPhase.stopped),
      );
}
