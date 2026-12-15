// What a scan of the local folders found, for the reader to see: the scanner
// used to say it in the debug log only.
import 'package:flutter/foundation.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/modules/library/providers/local_scan_plan.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

export 'package:mangayomi/modules/library/providers/local_scan_plan.dart'
    show LocalScanSkip, LocalScanSkipReason;

part 'local_scan_report.g.dart';

/// Why the series of a local folder could not be checked.
enum LocalFolderUnavailableReason {
  /// The folder is not there: a drive that is not connected, a folder moved.
  notFound,

  /// Listed as empty while the library holds series from it. An emptied
  /// folder and one that could not be read look the same, so its series are
  /// never called missing.
  emptyOrUnreadable,
}

@immutable
class LocalScanUnavailableFolder {
  const LocalScanUnavailableFolder({
    required this.name,
    required this.path,
    required this.reason,
    this.seriesCount = 0,
  });

  final String name;
  final String path;
  final LocalFolderUnavailableReason reason;

  /// The series the library holds from this folder, which cannot be opened
  /// until it is back.
  final int seriesCount;
}

@immutable
class LocalScanReport {
  const LocalScanReport({
    this.finishedAt,
    this.addedMangaIds = const [],
    this.addedChapters = 0,
    this.removedCount = 0,
    this.seriesSeen = 0,
    this.skipped = const [],
    this.missingMangaIds = const [],
    this.unavailableFolders = const [],
  });

  final DateTime? finishedAt;

  /// The series this scan created.
  final List<int> addedMangaIds;

  /// The chapters, episodes and book chapters this scan created, in new and
  /// known series alike.
  final int addedChapters;

  /// Browse-only series (not in the library) whose folder or file was gone
  /// from a readable local folder, removed automatically by this scan.
  final int removedCount;

  /// The series found on disk, new or not.
  final int seriesSeen;
  final List<LocalScanSkip> skipped;

  /// Series of the library whose folder or file is gone from a local folder
  /// that was read.
  final List<int> missingMangaIds;
  final List<LocalScanUnavailableFolder> unavailableFolders;

  /// Whether there is anything to list beyond "up to date".
  bool get hasDetails =>
      addedMangaIds.isNotEmpty ||
      addedChapters > 0 ||
      skipped.isNotEmpty ||
      missingMangaIds.isNotEmpty ||
      unavailableFolders.isNotEmpty;

  /// This report and [other] as one: a scan reads each local folder in turn.
  LocalScanReport merge(LocalScanReport other) => LocalScanReport(
    finishedAt: other.finishedAt ?? finishedAt,
    addedMangaIds: [...addedMangaIds, ...other.addedMangaIds],
    addedChapters: addedChapters + other.addedChapters,
    removedCount: removedCount + other.removedCount,
    seriesSeen: seriesSeen + other.seriesSeen,
    skipped: [...skipped, ...other.skipped],
    missingMangaIds: [...missingMangaIds, ...other.missingMangaIds],
    unavailableFolders: [...unavailableFolders, ...other.unavailableFolders],
  );

  LocalScanReport finished(DateTime at) => LocalScanReport(
    finishedAt: at,
    addedMangaIds: addedMangaIds,
    addedChapters: addedChapters,
    removedCount: removedCount,
    seriesSeen: seriesSeen,
    skipped: skipped,
    missingMangaIds: missingMangaIds,
    unavailableFolders: unavailableFolders,
  );
}

/// The outcome of a scan in a toast: one line per thing that happened, or
/// that nothing did.
String localScanSummary(AppLocalizations l10n, LocalScanReport report) {
  final lines = [
    if (report.addedMangaIds.isNotEmpty || report.addedChapters > 0)
      l10n.local_scan_summary_added(
        report.addedMangaIds.length,
        report.addedChapters,
      ),
    if (report.removedCount > 0)
      l10n.local_scan_summary_removed(report.removedCount),
    if (report.skipped.isNotEmpty)
      l10n.local_scan_summary_skipped(report.skipped.length),
    if (report.missingMangaIds.isNotEmpty)
      l10n.local_scan_summary_missing(report.missingMangaIds.length),
    if (report.unavailableFolders.isNotEmpty)
      l10n.local_scan_summary_unavailable(report.unavailableFolders.length),
  ];
  // Skipped folders are skipped again by every scan: alone, they do not make
  // the folders any less up to date.
  if (report.addedMangaIds.isEmpty &&
      report.addedChapters == 0 &&
      report.removedCount == 0 &&
      report.missingMangaIds.isEmpty &&
      report.unavailableFolders.isEmpty) {
    lines.insert(0, l10n.local_scan_nothing_new);
  }
  return lines.join('\n');
}

/// Why [skip] was left out, in one line.
String localScanSkipReason(AppLocalizations l10n, LocalScanSkip skip) {
  final detail = skip.detail;
  return switch (skip.reason) {
    LocalScanSkipReason.emptyFolder => l10n.local_scan_reason_empty,
    LocalScanSkipReason.noSupportedContent =>
      detail == null || detail.isEmpty
          ? l10n.local_scan_reason_no_content
          : '${l10n.local_scan_reason_no_content} · $detail',
    LocalScanSkipReason.tooFewImages => l10n.local_scan_reason_too_few_images,
    LocalScanSkipReason.nestedTooDeep => l10n.local_scan_reason_nested,
    LocalScanSkipReason.unreadable => l10n.local_scan_reason_unreadable(
      detail ?? '',
    ),
  };
}

/// Why the series of [folder] could not be checked, and how many they are.
String localScanUnavailableReason(
  AppLocalizations l10n,
  LocalScanUnavailableFolder folder,
) {
  final reason = switch (folder.reason) {
    LocalFolderUnavailableReason.notFound =>
      l10n.local_scan_reason_folder_not_found,
    LocalFolderUnavailableReason.emptyOrUnreadable =>
      l10n.local_scan_reason_folder_unreadable,
  };
  return folder.seriesCount == 0
      ? reason
      : '$reason · ${l10n.local_scan_unavailable_series(folder.seriesCount)}';
}

@immutable
class LocalScanStatus {
  const LocalScanStatus({this.running = false, this.last});

  /// A scan is under way, whoever started it: the launch, a download that
  /// ended, the reader.
  final bool running;

  /// What the last scan of this session found.
  final LocalScanReport? last;
}

/// Whether the local folders are being scanned, and what the last scan found.
/// Kept for the session: the scan itself is disposed of as soon as it ends.
@Riverpod(keepAlive: true)
class LocalScanState extends _$LocalScanState {
  @override
  LocalScanStatus build() => const LocalScanStatus();

  void started() {
    if (!ref.mounted) return;
    state = LocalScanStatus(running: true, last: state.last);
  }

  /// [report] is null for a scan that ended without one, which leaves the
  /// last report in place.
  void finished(LocalScanReport? report) {
    if (!ref.mounted) return;
    state = LocalScanStatus(last: report ?? state.last);
  }
}
