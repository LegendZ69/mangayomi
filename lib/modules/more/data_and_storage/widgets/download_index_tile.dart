import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/download_index.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:shiori/shiori.dart';

/// Compares the downloaded marks with the files on disk and fixes the wrong
/// ones, in both directions: a restored backup, or folders deleted by hand,
/// leave chapters marked that cannot be read offline.
class DownloadIndexTile extends StatefulWidget {
  const DownloadIndexTile({
    super.key,
    this.check = checkDownloadIndex,
    this.apply = applyDownloadIndexDiff,
  });

  /// Overridable for tests, which have no download folder.
  final Future<DownloadIndexDiff> Function() check;
  final Future<void> Function(DownloadIndexDiff diff) apply;

  @override
  State<DownloadIndexTile> createState() => _DownloadIndexTileState();
}

class _DownloadIndexTileState extends State<DownloadIndexTile> {
  /// While the disk is read, which can take a moment on a large library.
  bool _busy = false;

  Future<void> _check() async {
    final l10n = context.l10n;
    setState(() => _busy = true);
    final DownloadIndexDiff diff;
    try {
      diff = await widget.check();
    } catch (e, stack) {
      toastError(e, stack: stack, source: 'check_downloads');
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (diff.unreachable) {
      botToast(l10n.check_downloads_unreachable, tone: ShioriToastTone.warning);
      return;
    }
    if (diff.isClean) {
      botToast(
        l10n.check_downloads_all_good(diff.checked),
        tone: ShioriToastTone.success,
      );
      return;
    }
    if (!mounted) return;
    // Asked first, with the numbers: a mark taken away cannot be put back
    // from the app, short of downloading the chapter again.
    final confirmed = await showShioriConfirm(
      context,
      title: l10n.check_downloads_fix_title,
      message: l10n.check_downloads_fix_message(
        diff.staleIds.length,
        diff.restorable.length,
      ),
      confirmLabel: l10n.check_downloads_fix,
    );
    if (!confirmed) return;
    try {
      await widget.apply(diff);
    } catch (e, stack) {
      toastError(e, stack: stack, source: 'check_downloads');
      return;
    }
    botToast(l10n.check_downloads_done, tone: ShioriToastTone.success);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ShioriSettingRow(
      icon: Symbols.rule_folder_rounded,
      title: l10n.check_downloads,
      subtitle: l10n.check_downloads_subtitle,
      enabled: !_busy,
      trailing: _busy ? const ShioriLoading.inline() : null,
      onTap: _busy ? null : _check,
    );
  }
}
