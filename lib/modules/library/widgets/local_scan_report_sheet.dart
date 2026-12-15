import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/core/navigation/app_navigator.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/providers/file_scanner.dart';
import 'package:mangayomi/modules/library/providers/local_scan_report.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/item_type_localization.dart';
import 'package:mangayomi/utils/localized_message.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Scans the local folders and says what came of it in a toast, with the
/// list behind "Details".
///
/// [quiet] is for a scan nobody asked for (the one at launch): it only
/// speaks when it added series. Returns the report, or null when the scan
/// failed.
Future<LocalScanReport?> runLocalScanWithReport(
  WidgetRef ref, {
  bool quiet = false,
}) async {
  // The container, not the ref: the screen that asked may be gone by the
  // time a large folder has been read.
  final container = ref.container;
  if (!container.read(localScanStateProvider).running) {
    // A scan that has ended is only disposed of a moment later, and until
    // then reading it hands back the ended one. One under way is joined.
    container.invalidate(scanLocalLibraryProvider);
  }
  try {
    await container.read(scanLocalLibraryProvider.future);
  } catch (e, stack) {
    // A scan nobody asked for fails as quietly as it runs.
    if (quiet) {
      recordError(e, stack: stack, source: 'local_library_scan');
    } else {
      toastError(e, stack: stack, source: 'local_library_scan');
    }
    return null;
  }
  final report = container.read(localScanStateProvider).last;
  if (report == null) return null;
  if (quiet && report.addedMangaIds.isEmpty) return report;
  botToast(
    localizedMessage((l10n) => localScanSummary(l10n, report)),
    second: 6,
    tone: report.addedMangaIds.isEmpty && report.removedCount == 0
        ? ShioriToastTone.info
        : ShioriToastTone.success,
    actions: [
      if (report.hasDetails)
        ShioriToastAction(
          localizedMessage((l10n) => l10n.local_scan_details),
          () {
            final context = navigatorKey.currentContext;
            if (context != null) showLocalScanReportSheet(context, report);
          },
        ),
    ],
  );
  return report;
}

/// Lists what [report] holds: the series added, the folders left out and
/// why, the series whose files are gone, the folders that were not there.
Future<void> showLocalScanReportSheet(
  BuildContext context,
  LocalScanReport report,
) => showShioriSheet<void>(
  context,
  title: context.l10n.local_scan_report,
  builder: (_) => _LocalScanReportSheet(report: report),
);

/// The series of [mangas] that can no longer be found where the scan looked
/// for them. Asked again just before they are removed: a report can be a few
/// minutes old, and a drive may have been plugged back in since.
Future<List<Manga>> localSeriesStillMissing(List<Manga> mangas) async {
  final stillMissing = <Manga>[];
  for (final manga in mangas) {
    final link = manga.link;
    if (link == null || link.isEmpty) continue;
    final path = await resolveLocalArchivePath(link);
    if (await FileSystemEntity.type(path) == FileSystemEntityType.notFound) {
      stillMissing.add(manga);
    }
  }
  return stillMissing;
}

class _LocalScanReportSheet extends StatefulWidget {
  const _LocalScanReportSheet({required this.report});

  final LocalScanReport report;

  @override
  State<_LocalScanReportSheet> createState() => _LocalScanReportSheetState();
}

class _LocalScanReportSheetState extends State<_LocalScanReportSheet> {
  List<Manga> _added = const [];
  List<Manga> _missing = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  // Read again after each action: a series removed since the scan, here or
  // elsewhere, is simply no longer listed.
  void _load() {
    _added = _stored(widget.report.addedMangaIds);
    _missing = _stored(widget.report.missingMangaIds);
  }

  List<Manga> _stored(List<int> ids) => ids.isEmpty
      ? const []
      : mangaRepository.getAllByIds(ids).nonNulls.toList();

  /// Puts every added series in the library at once, with Undo: it is as
  /// easy to take back as it is to do.
  Future<void> _addAll() async {
    final l10n = context.l10n;
    final changed = _added.where((m) => !(m.favorite ?? false)).toList();
    if (changed.isEmpty) return;
    final dateAddedBefore = {for (final m in changed) m.id: m.dateAdded};
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final manga in changed) {
      manga
        ..favorite = true
        ..dateAdded = now
        ..updatedAt = now;
    }
    await mangaRepository.putAll(changed);
    if (mounted) setState(_load);
    botToast(
      l10n.local_scan_added_to_library(changed.length),
      second: 6,
      tone: ShioriToastTone.success,
      actions: [
        ShioriToastAction(l10n.undo, () async {
          // As stored now: a series opened and changed meanwhile keeps
          // what changed, and one removed meanwhile stays removed.
          final current = _stored([for (final m in changed) ?m.id]);
          for (final manga in current) {
            manga
              ..favorite = false
              ..dateAdded = dateAddedBefore[manga.id]
              ..updatedAt = DateTime.now().millisecondsSinceEpoch;
          }
          await mangaRepository.putAll(current);
          if (mounted) setState(_load);
        }),
      ],
    );
  }

  /// Removes the series whose files are gone. Their history goes with them
  /// and nothing brings it back, so this one asks first.
  Future<void> _removeMissing() async {
    final l10n = context.l10n;
    final confirmed = await showShioriConfirm(
      context,
      title: l10n.remove_entries_confirm(_missing.length),
      confirmLabel: l10n.remove,
      destructive: true,
    );
    if (!confirmed) return;
    await mangaRepository.wipeMangas(await localSeriesStillMissing(_missing));
    if (mounted) setState(_load);
  }

  @override
  Widget build(BuildContext context) => LocalScanReportView(
    report: widget.report,
    added: _added,
    missing: _missing,
    onAddAll: _addAll,
    onRemoveMissing: _removeMissing,
  );
}

/// The inside of the report sheet. [added] and [missing] are the series of
/// the report still in the database.
class LocalScanReportView extends StatelessWidget {
  const LocalScanReportView({
    super.key,
    required this.report,
    required this.added,
    required this.missing,
    this.onAddAll,
    this.onRemoveMissing,
  });

  final LocalScanReport report;
  final List<Manga> added;
  final List<Manga> missing;
  final VoidCallback? onAddAll;
  final VoidCallback? onRemoveMissing;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final showAdded = added.isNotEmpty || report.addedChapters > 0;
    if (!showAdded &&
        report.skipped.isEmpty &&
        missing.isEmpty &&
        report.unavailableFolders.isEmpty) {
      return ShioriEmptyState(
        icon: Symbols.check_circle_rounded,
        title: l10n.local_scan_nothing_new,
        message: l10n.local_scan_nothing_new_hint,
        compact: true,
      );
    }
    // Settings rows rather than list rows: a reason can need a second line,
    // which a list row cuts short.
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: ShioriSpace.s16),
      children: [
        if (showAdded) ...[
          ShioriSectionHeader(
            title: l10n.local_scan_section_added,
            count: added.length,
            // Nothing to offer once every one of them is in the library.
            actionLabel: added.any((m) => !(m.favorite ?? false))
                ? l10n.add_all_to_library
                : null,
            onAction: onAddAll,
          ),
          _Note(
            l10n.local_scan_summary_added(added.length, report.addedChapters),
          ),
          for (final manga in added)
            ShioriSettingRow(
              title: manga.name ?? '',
              subtitle: [
                manga.itemType.localized(l10n),
                if (manga.favorite ?? false) l10n.in_library,
              ].join(' · '),
            ),
        ],
        if (report.skipped.isNotEmpty) ...[
          ShioriSectionHeader(
            title: l10n.local_scan_section_skipped,
            count: report.skipped.length,
          ),
          for (final skip in report.skipped)
            ShioriSettingRow(
              title: skip.name,
              subtitle: localScanSkipReason(l10n, skip),
            ),
        ],
        if (missing.isNotEmpty) ...[
          ShioriSectionHeader(
            title: l10n.local_scan_section_missing,
            count: missing.length,
            actionLabel: l10n.remove,
            onAction: onRemoveMissing,
          ),
          for (final manga in missing)
            ShioriSettingRow(
              title: manga.name ?? '',
              subtitle: manga.itemType.localized(l10n),
            ),
        ],
        if (report.unavailableFolders.isNotEmpty) ...[
          ShioriSectionHeader(
            title: l10n.local_scan_section_unavailable,
            count: report.unavailableFolders.length,
          ),
          for (final folder in report.unavailableFolders)
            ShioriSettingRow(
              title: folder.name.isEmpty ? folder.path : folder.name,
              subtitle: localScanUnavailableReason(l10n, folder),
            ),
        ],
      ],
    );
  }
}

/// A muted line under a section's header.
class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      ShioriSpace.s16,
      0,
      ShioriSpace.s16,
      ShioriSpace.s8,
    ),
    child: Text(text, style: context.shiori.caption),
  );
}
