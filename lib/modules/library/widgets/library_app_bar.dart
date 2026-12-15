import 'package:mangayomi/utils/platform_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/widgets/collapsing_header.dart';
import 'package:mangayomi/modules/main_view/nav_groups.dart';
import 'package:mangayomi/modules/main_view/widgets/nav_group_switcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/library_screen.dart';
import 'package:mangayomi/modules/library/providers/isar_providers.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/widgets/library_body.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/modules/library/widgets/library_settings_sheet.dart';
import 'package:mangayomi/modules/library/widgets/local_scan_report_sheet.dart';
import 'package:mangayomi/modules/library/widgets/search_text_form_field.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/widgets/error_text.dart';
import 'package:mangayomi/modules/widgets/progress_center.dart';
import 'package:mangayomi/modules/library/widgets/library_update_runner.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/library_updater.dart';
import 'package:mangayomi/utils/item_type_localization.dart';
import 'package:mangayomi/modules/manga/widgets/manga_image_card_widget.dart';
import 'package:mangayomi/modules/widgets/tv_menu.dart';
import 'package:mangayomi/modules/library/widgets/library_entry_utils.dart';
import 'package:shiori/shiori.dart';

/// The series the library menu's first Update entry refreshes, out of
/// [all], every series of this media: with category tabs ([isCategory]), the
/// tab's, that is those of [categoryId] or, for null, the uncategorised ones;
/// without tabs, all of them.
List<Manga> libraryUpdateTargets(
  List<Manga> all, {
  required int? categoryId,
  required bool isCategory,
}) {
  if (!isCategory) return all;
  if (categoryId == null) {
    return all
        .where((m) => m.categories == null || m.categories!.isEmpty)
        .toList();
  }
  return all.where((m) => m.categories?.contains(categoryId) ?? false).toList();
}

/// The series an update of the whole library refreshes: every one of this
/// media but the local ones, which have no source to ask, as the Updates
/// tab's Refresh takes them.
List<Manga> wholeLibraryUpdateTargets(List<Manga> all) =>
    all.where((m) => !(m.isLocalArchive ?? false)).toList();

/// AppBar for the library screen.
///
/// Handles search mode, long-press selection mode, and the popup menu.
class LibraryAppBar extends ConsumerWidget implements PreferredSizeWidget {
  final ItemType itemType;
  final bool isNotFiltering;
  final bool showNumbersOfItems;
  final int numberOfItems;
  final List<Manga> entries;

  /// Every entry of this library, before any filter or tab: what the
  /// filter sheet offers to filter by, and what its filters apply to.
  final List<Manga> libraryEntries;
  final bool isCategory;
  final int? categoryId;

  /// The name of the tab in view, with category tabs: what the menu's first
  /// Update entry names. Null leaves the one entry for the whole library.
  final String? categoryName;
  final Settings settings;
  final bool isSearch;
  final bool ignoreFiltersOnSearch;
  final TextEditingController textEditingController;
  final VoidCallback onSearchToggle;
  final VoidCallback onSearchClear;
  final ValueChanged<bool> onIgnoreFiltersChanged;
  final TickerProvider vsync;

  /// Whether the library's switcher has scrolled out of sight; grouped, the
  /// title then names the media instead of the group.
  final ValueListenable<bool>? headerCollapsed;

  const LibraryAppBar({
    super.key,
    required this.itemType,
    required this.isNotFiltering,
    required this.showNumbersOfItems,
    required this.numberOfItems,
    required this.entries,
    required this.libraryEntries,
    required this.isCategory,
    required this.categoryId,
    this.categoryName,
    required this.settings,
    required this.isSearch,
    required this.ignoreFiltersOnSearch,
    required this.textEditingController,
    required this.onSearchToggle,
    required this.onSearchClear,
    required this.onIgnoreFiltersChanged,
    required this.vsync,
    this.headerCollapsed,
  });

  @override
  Size get preferredSize => Size.fromHeight(AppBar().preferredSize.height);

  /// Whether the menu offers to update the tab in view apart from the whole
  /// library.
  bool get _updatesCategory => isCategory && categoryName != null;

  /// The library menu actions, shared by the popup off-TV and the centred TV
  /// menu.
  void _onLibraryMenu(
    BuildContext context,
    WidgetRef ref,
    int value,
    AsyncValue<List<Manga>> manga,
    AsyncValue<List<Manga>> allManga,
  ) {
    if (value == 0) {
      // Not as a whole-library run: a category set to skip library updates
      // can still be refreshed on purpose.
      manga.whenData((value) {
        updateLibrary(
          ref: ref,
          context: context,
          mangaList: value,
          itemType: itemType,
        );
      });
    } else if (value == 5) {
      // What the Updates tab's Refresh does, categories set to skip library
      // updates left out.
      allManga.whenData((value) {
        updateLibrary(
          ref: ref,
          context: context,
          mangaList: wholeLibraryUpdateTargets(value),
          itemType: itemType,
          wholeLibrary: true,
        );
      });
    } else if (value == 6) {
      // The text as typed: global search reads it as one query.
      context.push(
        '/globalSearch',
        extra: (textEditingController.text.trim(), itemType),
      );
    } else if (value == 1) {
      // Among the entries on screen: one hidden by the search or a filter
      // is not what the library offers.
      if (entries.isEmpty) return;
      final randomManga = (entries.toList()..shuffle()).first;
      pushToMangaReaderDetail(
        ref: ref,
        archiveId: randomManga.isLocalArchive ?? false ? randomManga.id : null,
        context: context,
        lang: randomManga.lang ?? '',
        mangaM: randomManga,
        source: randomManga.source ?? '',
        sourceId: randomManga.sourceId,
      );
    } else if (value == 2) {
      showImportLocalDialog(context, itemType);
    } else if (value == 3 && itemType == ItemType.anime) {
      addTorrent(context);
    } else if (value == 4) {
      runLocalScanWithReport(ref);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLongPressed = ref.watch(isLongPressedStateProvider);
    final mangaIdsList = ref.watch(mangasListStateProvider);
    final allMangaStream = ref.watch(
      getAllMangaStreamProvider(categoryId: null, itemType: itemType),
    );
    final manga = allMangaStream.whenData(
      (allMangas) => libraryUpdateTargets(
        allMangas,
        categoryId: categoryId,
        isCategory: isCategory,
      ),
    );
    final l10n = l10nLocalizations(context)!;
    // Read on each build: the screen rebuilds the bar shortly after typing.
    final hasQuery = isSearch && textEditingController.text.trim().isNotEmpty;

    if (isLongPressed) {
      return manga.when(
        data: (_) => _SelectionAppBar(
          itemType: itemType,
          mangaIdsList: mangaIdsList,
          entries: entries,
          settings: settings,
        ),
        error: (error, _) => ErrorText(error),
        loading: () => const ProgressCenter(),
      );
    }

    void onMenu(int value) =>
        _onLibraryMenu(context, ref, value, manga, allMangaStream);

    return AppBar(
      elevation: 0,
      backgroundColor: Colors.transparent,
      // The search field has its own back button.
      automaticallyImplyLeading: !isSearch,
      title: isSearch
          ? null
          : Row(
              spacing: ShioriSpace.s8,
              children: [
                Flexible(
                  child: ValueListenableBuilder<bool>(
                    valueListenable:
                        headerCollapsed ?? const AlwaysStoppedAnimation(false),
                    builder: (context, collapsed, _) => CollapsingTitle(
                      isGroupedNavRoute(ref, libraryRouteFor(itemType)) &&
                              !collapsed
                          ? navGroupTitle(context, libraryRouteFor(itemType))
                          : itemType.localized(l10n),
                      style: context.shiori.text.screenTitle.copyWith(
                        color: context.shiori.color.fg,
                      ),
                    ),
                  ),
                ),
                if (showNumbersOfItems)
                  EntryBadgeChip(label: numberOfItems.toString()),
              ],
            ),
      actions: [
        // Stop a running library update. Only shown while one is in progress.
        if (ref.watch(libraryUpdateProvider.select((s) => s.running)))
          IconButton(
            splashRadius: 20,
            tooltip: l10n.cancel,
            onPressed: () =>
                ref.read(libraryUpdateProvider.notifier).requestCancel(),
            icon: const Icon(Symbols.stop_circle_rounded),
          ),
        isSearch
            ? SeachFormTextField(
                onChanged: (_) => onSearchClear(),
                onPressed: () {
                  textEditingController.clear();
                  onSearchToggle();
                },
                controller: textEditingController,
                onSuffixPressed: () {
                  textEditingController.clear();
                  onSearchClear();
                },
              )
            : IconButton(
                splashRadius: 20,
                onPressed: () {
                  textEditingController.clear();
                  onSearchToggle();
                },
                tooltip: MaterialLocalizations.of(context).searchFieldLabel,
                icon: const Icon(Symbols.search_rounded),
              ),
        // Checkbox when searching library to ignore filters
        if (isSearch)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isMobile
                    ? l10n.ignore_filters.replaceFirst(' ', '\n')
                    : l10n.ignore_filters.replaceAll('\n', ''),
                textAlign: TextAlign.center,
              ),
              Checkbox(
                value: ignoreFiltersOnSearch,
                onChanged: (val) {
                  onIgnoreFiltersChanged(val ?? false);
                },
              ),
            ],
          ),
        IconButton(
          splashRadius: 20,
          onPressed: () {
            showLibrarySettingsSheet(
              context: context,
              vsync: vsync,
              settings: settings,
              itemType: itemType,
              entries: libraryEntries,
            );
          },
          tooltip: l10n.filter,
          // An active filter is the accent, filled, so a library that looks
          // short is never a mystery.
          icon: Icon(
            Symbols.filter_list_rounded,
            fill: isNotFiltering ? 0 : 1,
            color: isNotFiltering ? null : context.shiori.color.accentInk,
          ),
        ),
        // Torrent stream is anime-only, so the menu's values are not its
        // indices: keep label and value paired.
        if (isTv)
          Builder(
            builder: (context) {
              final entries = <(String, int)>[
                if (hasQuery) (l10n.search_all_sources, 6),
                if (_updatesCategory) ...[
                  (l10n.update_category(categoryName!), 0),
                  (l10n.update_library, 5),
                ] else
                  (context.l10n.update_library, 5),
                (l10n.open_random_entry, 1),
                (l10n.import, 2),
                if (itemType == ItemType.anime) (l10n.torrent_stream, 3),
                (l10n.rescan_local_folder, 4),
              ];
              return IconButton(
                tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                icon: const Icon(Symbols.more_vert_rounded),
                onPressed: () async {
                  final picked = await showTvMenu(
                    context,
                    title: l10n.library,
                    options: [for (final e in entries) TvMenuOption(e.$1)],
                  );
                  if (picked != null && context.mounted) {
                    _onLibraryMenu(
                      context,
                      ref,
                      entries[picked].$2,
                      manga,
                      allMangaStream,
                    );
                  }
                },
              );
            },
          )
        else
          ShioriMenuButton(
            tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
            items: [
              // The library's search handed on to the sources.
              if (hasQuery)
                ShioriMenuItem(
                  label: l10n.search_all_sources,
                  icon: Symbols.travel_explore_rounded,
                  onSelected: () => onMenu(6),
                ),
              if (_updatesCategory) ...[
                ShioriMenuItem(
                  label: l10n.update_category(categoryName!),
                  icon: Symbols.refresh_rounded,
                  onSelected: () => onMenu(0),
                ),
                ShioriMenuItem(
                  label: l10n.update_library,
                  icon: Symbols.sync_rounded,
                  onSelected: () => onMenu(5),
                ),
              ] else
                ShioriMenuItem(
                  label: l10n.update_library,
                  icon: Symbols.refresh_rounded,
                  onSelected: () => onMenu(5),
                ),
              ShioriMenuItem(
                label: l10n.open_random_entry,
                icon: Symbols.shuffle_rounded,
                onSelected: () => onMenu(1),
              ),
              ShioriMenuItem(
                label: l10n.import,
                icon: Symbols.file_open_rounded,
                onSelected: () => onMenu(2),
              ),
              if (itemType == ItemType.anime)
                ShioriMenuItem(
                  label: l10n.torrent_stream,
                  icon: Symbols.podcasts_rounded,
                  onSelected: () => onMenu(3),
                ),
              // Where the series it finds end up, so not only in Settings.
              ShioriMenuItem(
                label: l10n.rescan_local_folder,
                icon: Symbols.folder_managed_rounded,
                onSelected: () => onMenu(4),
              ),
            ],
          ),
      ],
    );
  }
}

/// AppBar shown when items are long-pressed for bulk selection.
///
/// Its actions work on [entries], what is on screen: run on the whole
/// category, Select all picked up what the search or a filter hid, and the
/// bulk actions then changed or removed those too.
class _SelectionAppBar extends ConsumerWidget {
  final ItemType itemType;
  final Set<int> mangaIdsList;
  final List<Manga> entries;
  final Settings settings;

  const _SelectionAppBar({
    required this.itemType,
    required this.mangaIdsList,
    required this.entries,
    required this.settings,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLongPressed = ref.watch(isLongPressedStateProvider);
    return Container(
      color: context.shiori.color.ink0,
      child: AppBar(
        title: Text(context.l10n.n_selected(mangaIdsList.length)),
        backgroundColor: context.shiori.color.accent.withValues(
          alpha: Alphas.accentTint,
        ),
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () {
            ref.read(mangasListStateProvider.notifier).clear();
            ref
                .read(isLongPressedStateProvider.notifier)
                .update(!isLongPressed);
          },
          icon: const Icon(Symbols.close_rounded),
        ),
        actions: [
          IconButton(
            tooltip: MaterialLocalizations.of(context).selectAllButtonLabel,
            onPressed: () {
              for (var manga in entries) {
                ref.read(mangasListStateProvider.notifier).selectAll(manga);
              }
            },
            icon: const Icon(Symbols.select_all_rounded),
          ),
          IconButton(
            tooltip: context.l10n.select_between,
            onPressed: () {
              // Between two covers as the grid shows them, reversed or not.
              final sort = ref.read(
                sortLibraryMangaStateProvider(
                  itemType: itemType,
                  settings: settings,
                ),
              );
              final shown = libraryDisplayOrder(
                entries,
                reverse: sort.reverse ?? false,
                sortType: sort.index ?? 0,
                settings: settings,
              );
              final start = shown.indexWhere(
                (manga) => mangaIdsList.contains(manga.id),
              );
              final end = shown.lastIndexWhere(
                (manga) => mangaIdsList.contains(manga.id),
              );

              if (start < 0 || end <= start) return;

              for (var i = start + 1; i < end; i++) {
                final manga = shown[i];
                if (!mangaIdsList.contains(manga.id)) {
                  ref.read(mangasListStateProvider.notifier).selectAll(manga);
                }
              }
            },
            icon: const Icon(Symbols.expand_rounded),
          ),
          IconButton(
            tooltip: context.l10n.invert_selection,
            onPressed: () {
              for (var manga in entries) {
                ref.read(mangasListStateProvider.notifier).selectSome(manga);
              }
              // Nothing left selected ends the selection. A count compared
              // with the tab's missed the ids kept from another tab, and
              // ended it with those still selected.
              if (ref.read(mangasListStateProvider).isEmpty) {
                ref.read(isLongPressedStateProvider.notifier).update(false);
              }
            },
            icon: const Icon(Symbols.flip_to_back_rounded),
          ),
        ],
      ),
    );
  }
}
