import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/manga/download/providers/download_gate.dart';
import 'package:mangayomi/modules/manga/download/providers/download_provider.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/utils/haptics.dart';
import 'package:shiori/shiori.dart';

/// The swipe actions on a chapter row, wherever the row is: a series'
/// chapter list or Updates. Each direction does what Settings › Reader ›
/// Chapter swipe actions says (bookmark, read, download) and snaps back.
class ChapterSwipe extends ConsumerStatefulWidget {
  const ChapterSwipe({
    super.key,
    required this.chapter,
    required this.builder,
    this.enabled = true,
    this.canDownload = true,
  });

  final Chapter chapter;

  /// The row. It is built again as soon as a swipe changes [chapter], so a
  /// chapter marked read dims at once rather than when the list reloads from
  /// the database.
  final WidgetBuilder builder;

  /// Off while selecting, where a swipe would fight the selection.
  final bool enabled;

  /// False where the row has no download button (a local series, a source
  /// that is not installed): a download swipe there queued a download that
  /// could only fail, so that direction does nothing instead.
  final bool canDownload;

  @override
  ConsumerState<ChapterSwipe> createState() => _ChapterSwipeState();
}

class _ChapterSwipeState extends ConsumerState<ChapterSwipe> {
  Chapter get chapter => widget.chapter;

  @override
  Widget build(BuildContext context) {
    const off = ChapterSwipeAction.disabled;
    ChapterSwipeAction allowed(ChapterSwipeAction action) =>
        !widget.canDownload && action == ChapterSwipeAction.download
        ? off
        : action;
    final start = allowed(ref.watch(chapterSwipeStartActionStateProvider));
    final end = allowed(ref.watch(chapterSwipeEndActionStateProvider));
    final direction = !widget.enabled || (start == off && end == off)
        ? DismissDirection.none
        : start == off
        ? DismissDirection.endToStart
        : end == off
        ? DismissDirection.startToEnd
        : DismissDirection.horizontal;
    return Dismissible(
      key: ValueKey('chapter_swipe_${chapter.id}'),
      direction: direction,
      confirmDismiss: (direction) async {
        final action = direction == DismissDirection.startToEnd ? start : end;
        selectionHaptic();
        // Read and bookmark change the chapter before it is saved, so the row
        // shows the change now; the row snaps back without waiting for the
        // save either.
        unawaited(performChapterSwipeAction(action, chapter, ref));
        if (mounted) setState(() {});
        return false; // Don't dismiss, snap back
      },
      // Directional: a start-to-end swipe goes leftwards in a right-to-left
      // language, and uncovers the right-hand side first.
      background: _background(context, start, AlignmentDirectional.centerStart),
      secondaryBackground: _background(
        context,
        end,
        AlignmentDirectional.centerEnd,
      ),
      child: Builder(builder: widget.builder),
    );
  }

  Widget _background(
    BuildContext context,
    ChapterSwipeAction action,
    AlignmentGeometry alignment,
  ) {
    final c = context.shiori.color;
    final (ShioriStatus, IconData)? look = switch (action) {
      ChapterSwipeAction.toggleBookmark => (
        c.unread,
        chapter.isBookmarked!
            ? Symbols.bookmark_remove_rounded
            : Symbols.bookmark_add_rounded,
      ),
      ChapterSwipeAction.toggleRead => (
        chapter.isRead! ? c.read : c.completed,
        chapter.isRead!
            ? Symbols.remove_done_rounded
            : Symbols.done_all_rounded,
      ),
      ChapterSwipeAction.download =>
        _isDownloaded(chapter)
            ? (c.error, Symbols.delete_rounded)
            : (c.downloaded, Symbols.download_rounded),
      ChapterSwipeAction.disabled => null,
    };
    if (look == null) return const SizedBox.shrink();
    final (tone, icon) = look;
    return Container(
      color: tone.background,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: ShioriSpace.s24),
      child: Icon(icon, fill: 1, color: tone.foreground),
    );
  }
}

bool _isDownloaded(Chapter chapter) {
  final download = downloadRepository.getByChapterId(chapter.id);
  return download != null && download.isDownload == true;
}

/// Does what a swipe on [chapter] is set to do.
Future<void> performChapterSwipeAction(
  ChapterSwipeAction action,
  Chapter chapter,
  WidgetRef ref,
) async {
  switch (action) {
    case ChapterSwipeAction.toggleBookmark:
      chapter.isBookmarked = !chapter.isBookmarked!;
      await chapterRepository.save(chapter);
    case ChapterSwipeAction.toggleRead:
      chapter.isRead = !chapter.isRead!;
      if (!chapter.isRead!) chapter.lastPageRead = "1";
      await chapterRepository.save(chapter);
    case ChapterSwipeAction.download:
      if (_isDownloaded(chapter)) {
        await chapter.deleteDownloadedFiles();
      } else if (!isDownloadScheduled(chapter.id)) {
        await downloadRepository.enqueue(chapter);
        if (ref.context.mounted) {
          ref.invalidate(downloadChapterProvider(chapter: chapter));
          ref.read(downloadChapterProvider(chapter: chapter));
        }
      }
    case ChapterSwipeAction.disabled:
      break;
  }
}
