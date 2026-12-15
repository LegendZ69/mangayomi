import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_header_action.dart';
import 'package:mangayomi/modules/manga/detail/library_category_label.dart';
import 'package:mangayomi/modules/library/utils/library_membership.dart';
import 'package:mangayomi/modules/more/categories/providers/isar_providers.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/mass_migration/services/mass_migration_service.dart';
import 'package:mangayomi/modules/library/widgets/category_selection_dialog.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/category_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/services/get_detail.dart';
import 'package:mangayomi/utils/constant.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/modules/manga/detail/manga_detail_view.dart';

enum _DuplicateLibraryAction { addAnyway, migrate }

class MangaDetailsView extends ConsumerStatefulWidget {
  final Manga manga;
  final bool sourceExist;
  final Function(bool) checkForUpdate;
  const MangaDetailsView({
    super.key,
    required this.sourceExist,
    required this.manga,
    required this.checkForUpdate,
  });

  @override
  ConsumerState<MangaDetailsView> createState() => _MangaDetailsViewState();
}

class _MangaDetailsViewState extends ConsumerState<MangaDetailsView> {
  /// "Add to library" entry point: checks whether this exact title is
  /// already favorited under a different source first, so the same manga
  /// can't end up as two separate library entries by accident. Only warns —
  /// the underlying add still runs unchanged when there's no duplicate, or
  /// once the user picks Add Anyway.
  Future<void> _onAddToLibraryPressed(BuildContext context) async {
    final model = widget.manga;
    final duplicates = (await mangaRepository.findFavoritesByItemTypeAndName(
      model.itemType,
      model.name,
    )).where((m) => m.id != model.id).toList();

    if (duplicates.isNotEmpty) {
      final oldManga = duplicates.first;
      final oldSource = oldManga.sourceId != null
          ? sourceRepository.getById(oldManga.sourceId!)
          : null;
      if (!context.mounted) return;
      final action = await _showAlreadyInLibraryDialog(
        context,
        model,
        oldSource?.name ?? '',
      );
      if (action == null) return;
      if (!context.mounted) return;
      if (action == _DuplicateLibraryAction.migrate) {
        await _migrateExistingToThisSource(context, oldManga, model);
        return;
      }
      // addAnyway falls through to the normal add below.
    }
    if (context.mounted) await _addToLibrary(context, model);
  }

  Future<void> _addToLibrary(BuildContext context, Manga model) async {
    final checkCategoryList = categoryRepository.isNotEmptyByItemType(
      model.itemType,
    );
    if (checkCategoryList) {
      showCategorySelectionDialog(
        context: context,
        ref: ref,
        itemType: model.itemType,
        singleManga: model,
      );
    } else {
      model.favorite = true;
      model.dateAdded = DateTime.now().millisecondsSinceEpoch;
      await mangaRepository.save(model);
    }
  }

  Future<_DuplicateLibraryAction?> _showAlreadyInLibraryDialog(
    BuildContext context,
    Manga model,
    String oldSourceName,
  ) {
    final l10n = l10nLocalizations(context)!;
    return showDialog<_DuplicateLibraryAction>(
      context: context,
      builder: (ctx) => ShioriDialog(
        title: model.name ?? '',
        content: Text(l10n.already_in_library(oldSourceName, model.name ?? '')),
        actions: [
          ShioriButton.quiet(
            label: l10n.cancel,
            onPressed: () => Navigator.pop(ctx),
          ),
          ShioriButton.secondary(
            label: l10n.add_anyway,
            onPressed: () =>
                Navigator.pop(ctx, _DuplicateLibraryAction.addAnyway),
          ),
          ShioriButton(
            label: l10n.migrate,
            onPressed: () =>
                Navigator.pop(ctx, _DuplicateLibraryAction.migrate),
          ),
        ],
      ),
    );
  }

  /// Rewrites [oldManga] (the existing library entry) to track this source
  /// instead, folding in its chapters/progress via the same path the manual
  /// Migrate screen uses, then drops [newManga] — the row for the page
  /// currently open — since its data is now redundant with the migrated
  /// [oldManga].
  Future<void> _migrateExistingToThisSource(
    BuildContext context,
    Manga oldManga,
    Manga newManga,
  ) async {
    // The dialog is closed by now: without a word here the choice looked
    // like it did nothing.
    final destinationSource = newManga.sourceId == null || newManga.link == null
        ? null
        : sourceRepository.getById(newManga.sourceId!);
    if (destinationSource == null) {
      botToast(l10nLocalizations(context)!.source_not_added);
      return;
    }

    final selectedManga = MManga(
      name: newManga.name,
      link: newManga.link,
      imageUrl: newManga.imageUrl,
    );
    try {
      final preview = await ref.read(
        getDetailProvider(
          url: newManga.link!,
          source: destinationSource,
        ).future,
      );
      await migrateLibraryItem(
        ref: ref,
        oldManga: oldManga,
        selectedManga: selectedManga,
        preview: preview,
        destinationSource: destinationSource,
      );
      await mangaRepository.deleteLibrarySourceGroup([newManga]);
    } catch (e, stack) {
      // Offline, a challenge, a rate limit: the fetch fails before the old
      // entry is rewritten.
      toastError(e, stack: stack, source: 'migrate duplicate');
      return;
    }
    if (context.mounted) Navigator.pop(context);
  }

  Size measureText(String text, TextStyle style) {
    final TextPainter textPainter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    return textPainter.size;
  }

  double calculateDynamicButtonWidth(
    String text,
    TextStyle textStyle,
    double padding,
  ) {
    final textSize = measureText(text, textStyle);
    return textSize.width + padding;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    bool? isLocalArchive = widget.manga.isLocalArchive ?? false;
    // The page rebuilds when the series changes; this follows a renamed or
    // reordered category.
    final categoryNames = libraryCategoryNames(
      widget.manga.categories,
      ref
              .watch(
                getMangaCategorieStreamProvider(
                  itemType: widget.manga.itemType,
                ),
              )
              .asData
              ?.value ??
          const [],
    );
    return Scaffold(
      body: MangaDetailView(
        titleDescription: Builder(
          builder: (context) {
            final tokens = context.shiori;
            final meta = tokens.text.meta.copyWith(color: tokens.color.fgMuted);
            final iconSize = tokens.scaled(14);
            return Padding(
              padding: const EdgeInsets.only(top: ShioriSpace.s4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: ShioriSpace.s4,
                    children: [
                      Icon(
                        Symbols.person_rounded,
                        size: iconSize,
                        color: tokens.color.fgMuted,
                      ),
                      Text(
                        // Null until the source fills it in (a Kotatsu
                        // restore, a title added from a tracker).
                        (widget.manga.author?.isEmpty ?? true)
                            ? l10n.unknown
                            : widget.manga.author!,
                        style: tokens.text.row.copyWith(color: tokens.color.fg),
                      ),
                    ],
                  ),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: ShioriSpace.s4,
                    children: [
                      Icon(
                        getMangaStatusIcon(widget.manga.status),
                        size: iconSize,
                        color: tokens.color.fgMuted,
                      ),
                      Text(
                        [
                          getMangaStatusName(widget.manga.status, context),
                          if (!isLocalArchive)
                            '${widget.manga.source!} (${widget.manga.lang!.toUpperCase()})',
                        ].join(' · '),
                        style: meta,
                      ),
                      // The source is no longer installed.
                      if (!isLocalArchive && !widget.sourceExist)
                        Icon(
                          Symbols.warning_rounded,
                          color: tokens.color.offline.foreground,
                          size: iconSize,
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        action: widget.manga.favorite!
            ? DetailHeaderAction(
                icon: Symbols.favorite_rounded,
                // Where it is filed, rather than "In library" for every
                // series; both, with the whole list, on hover and to a
                // screen reader.
                label: switch (categoryNames) {
                  [] => l10n.in_library,
                  [final only] => only,
                  [final first, ...] => l10n.category_and_more(
                    first,
                    categoryNames.length - 1,
                  ),
                },
                tooltip: libraryCategoryTooltip(l10n.in_library, categoryNames),
                active: true,
                onPressed: () =>
                    setInLibraryWithUndo(widget.manga, inLibrary: false),
                // As in Mihon: a tap takes it out, a long press keeps it and
                // changes its categories.
                onLongPress: () => showCategorySelectionDialog(
                  context: context,
                  ref: ref,
                  itemType: widget.manga.itemType,
                  singleManga: widget.manga,
                ),
              )
            : DetailHeaderAction(
                icon: Symbols.favorite_rounded,
                label: l10n.add_to_library,
                onPressed: () => _onAddToLibraryPressed(context),
              ),
        manga: widget.manga,
        sourceExist: widget.sourceExist,
        checkForUpdate: widget.checkForUpdate,
        itemType: widget.manga.itemType,
      ),
    );
  }
}
