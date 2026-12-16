import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/modules/widgets/entry_badge_chip.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/services/koharu/koharu_native_reader_service.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Displays a matched Local Source or Better Koharu chapter directly inside an
/// online manga's chapters list with full persistent read/bookmark state.
class LocalLinkedChapterTile extends ConsumerWidget {
  const LocalLinkedChapterTile({
    super.key,
    required this.entry,
    required this.hostManga,
    required this.onMutated,
  });

  final LocalLinkedChapter entry;
  final Manga hostManga;
  final VoidCallback onMutated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = l10nLocalizations(context)!;
    final tokens = context.shiori;
    final c = tokens.color;
    final isRead = entry.isRead;
    final metaColor = isRead
        ? c.fgMuted.withValues(alpha: Alphas.secondary)
        : c.fgMuted;
    final isKoharu = entry.kind == LocalLinkedChapterKind.koharuProject;
    final proj = entry.koharuProject;

    final badgeTone = isKoharu
        ? (proj?.isExported == true && !(proj?.hasUnexportedChanges ?? false)
              ? c.completed
              : proj?.hasAnyTranslation == true
              ? EntryBadgeChip.accent(context)
              : null)
        : c.completed;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openChapter(context, ref),
        onSecondaryTap: () => _showChapterMenu(context, ref),
        onLongPress: () => _showChapterMenu(context, ref),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ShioriSpace.s16,
            vertical: ShioriSpace.s12,
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 40,
                decoration: BoxDecoration(
                  color: isRead ? c.hairline : c.accent,
                  borderRadius: BorderRadius.circular(ShioriShape.pill),
                ),
              ),
              const SizedBox(width: ShioriSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (entry.isBookmarked)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              end: ShioriSpace.s4,
                            ),
                            child: Icon(
                              Symbols.bookmark_rounded,
                              fill: 1,
                              size: tokens.scaled(16),
                              color: c.accentInk,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.text.row.copyWith(
                              color: isRead ? c.fgMuted : c.fg,
                            ),
                          ),
                        ),
                        const SizedBox(width: ShioriSpace.s8),
                        EntryBadgeChip(
                          label: entry.badgeLabel,
                          tone: badgeTone,
                          strong: proj?.isOpenInKoharu == true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    DefaultTextStyle(
                      style: tokens.text.meta.copyWith(color: metaColor),
                      child: Row(
                        children: [
                          Text(
                            isKoharu
                                ? '${proj?.pageCount ?? 0} pages'
                                : l10n.local_source,
                          ),
                          if (!isRead &&
                              entry.lastPageRead.isNotEmpty &&
                              entry.lastPageRead != '1') ...[
                            const Text(' · '),
                            Text(l10n.page(entry.lastPageRead)),
                          ] else if (isRead) ...[
                            const Text(' · '),
                            const Text('Read'),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: ShioriSpace.s4),
              IconButton(
                tooltip: 'Local chapter options',
                icon: Icon(
                  Symbols.more_vert_rounded,
                  size: 18,
                  color: c.fgMuted,
                ),
                onPressed: () => _showChapterMenu(context, ref),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openChapter(BuildContext context, WidgetRef ref) async {
    if (entry.kind == LocalLinkedChapterKind.koharuProject &&
        entry.koharuProject != null) {
      await openKoharuInNativeReader(
        context: context,
        ref: ref,
        project: entry.koharuProject!,
        linkedManga: hostManga,
      );
      onMutated();
      return;
    }
    final chapter = entry.chapter;
    if (chapter == null) return;
    if (entry.sourceManga != null) {
      chapter.manga.value ??= entry.sourceManga;
    }
    await chapter.pushToReaderView(context, ignoreIsRead: true);
    onMutated();
  }

  Future<void> _showChapterMenu(BuildContext context, WidgetRef ref) async {
    final l10n = l10nLocalizations(context)!;
    await showShioriSheet<void>(
      context,
      title: entry.title,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Symbols.menu_book_rounded),
              title: const Text('Read'),
              onTap: () {
                Navigator.pop(sheetCtx);
                _openChapter(context, ref);
              },
            ),
            ListTile(
              leading: Icon(
                entry.isRead
                    ? Symbols.remove_done_rounded
                    : Symbols.done_all_rounded,
              ),
              title: Text(
                entry.isRead ? l10n.mark_as_unread : l10n.mark_as_read,
              ),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _toggleRead(ref);
              },
            ),
            ListTile(
              leading: Icon(
                entry.isBookmarked
                    ? Symbols.bookmark_remove_rounded
                    : Symbols.bookmark_add_rounded,
              ),
              title: Text(
                entry.isBookmarked ? l10n.remove_bookmark : l10n.bookmark,
              ),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _toggleBookmark(ref);
              },
            ),
            ListTile(
              leading: const Icon(Symbols.folder_special_rounded),
              title: const Text('Show in Local Source'),
              onTap: () {
                Navigator.pop(sheetCtx);
                openLocalSourceScreen(
                  context,
                  itemType: hostManga.itemType,
                  initialQuery: entry.sourceManga?.name ??
                      entry.koharuProject?.name ??
                      hostManga.name,
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<Chapter?> _ensureBackingChapter(WidgetRef ref) async {
    if (entry.chapter != null) {
      if (entry.sourceManga != null) {
        entry.chapter!.manga.value ??= entry.sourceManga;
      }
      return entry.chapter;
    }
    if (entry.kind == LocalLinkedChapterKind.koharuProject &&
        entry.koharuProject != null) {
      return ref
          .read(koharuNativeReaderServiceProvider)
          .ensureReaderChapter(entry.koharuProject!, linkedManga: hostManga);
    }
    return null;
  }

  Future<void> _toggleRead(WidgetRef ref) async {
    final chapter = await _ensureBackingChapter(ref);
    if (chapter == null) return;
    final nextRead = !(chapter.isRead ?? false);
    chapter.isRead = nextRead;
    if (!nextRead) chapter.lastPageRead = '1';
    chapter.updatedAt = DateTime.now().millisecondsSinceEpoch;
    final owner = chapter.manga.value ?? entry.sourceManga;
    if (owner != null) {
      chapter.manga.value = owner;
      await chapterRepository.putAllWithManga([chapter], owner);
    } else {
      await chapterRepository.putAll([chapter]);
    }
    onMutated();
  }

  Future<void> _toggleBookmark(WidgetRef ref) async {
    final chapter = await _ensureBackingChapter(ref);
    if (chapter == null) return;
    chapter.isBookmarked = !(chapter.isBookmarked ?? false);
    chapter.updatedAt = DateTime.now().millisecondsSinceEpoch;
    if (entry.sourceManga != null) {
      chapter.manga.value ??= entry.sourceManga;
    }
    await chapterRepository.putAll([chapter]);
    onMutated();
  }
}
