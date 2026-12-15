import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/browse/providers/browse_initial_tab_provider.dart';
import 'package:mangayomi/modules/browse/browse_screen.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/isar_providers.dart';
import 'package:mangayomi/modules/library/providers/library_filter_provider.dart';
import 'package:mangayomi/modules/library/providers/library_source_badge_provider.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/widgets/library_gridview_widget.dart';
import 'package:mangayomi/modules/library/widgets/library_listview_widget.dart';
import 'package:mangayomi/modules/library/widgets/library_entry_utils.dart';
import 'package:mangayomi/modules/widgets/cover_grid_skeleton.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/modules/library/widgets/library_update_runner.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:shiori/shiori.dart';

/// The entries of one category tab, or of every category when [categoryId]
/// is null and [withoutCategories] false, out of the one library stream
/// (not one Isar watch per tab).
///
/// A provider so the list keeps its identity between builds. It is a family
/// argument of [filteredLibraryMangaProvider], which tells lists apart by
/// identity: a list made in build() ran the whole filter and sort again on
/// every rebuild, each tap of a selection included.
final libraryCategoryEntriesProvider = Provider.autoDispose
    .family<
      AsyncValue<List<Manga>>,
      ({ItemType itemType, int? categoryId, bool withoutCategories})
    >((ref, tab) {
      final all = ref.watch(
        getAllMangaStreamProvider(categoryId: null, itemType: tab.itemType),
      );
      return all.whenData((allMangas) {
        if (tab.withoutCategories) {
          return allMangas
              .where((m) => m.categories == null || m.categories!.isEmpty)
              .toList();
        }
        if (tab.categoryId != null) {
          return allMangas
              .where((m) => m.categories?.contains(tab.categoryId) ?? false)
              .toList();
        }
        return allMangas;
      });
    });

/// [entries], filtered and sorted, in the order [LibraryBody] lays them out:
/// what acts on "the entries between two covers" has to see them as the grid
/// does.
List<Manga> libraryDisplayOrder(
  List<Manga> entries, {
  required bool reverse,
  required int sortType,
  required Settings settings,
}) {
  if (!reverse) return entries;
  // Reversed, the unread sort still keeps the fully read entries last.
  if (sortType == 3) {
    return sortByUnreadCount(
      entries,
      unreadCountOf: (manga) => manga.unreadChaptersCount(settings),
      descending: true,
    );
  }
  return entries.reversed.toList();
}

/// Displays the library body content for a given category (or uncategorized).
///
/// Uses [filteredLibraryMangaProvider] for cached, optimized filtering
/// instead of calling _filterAndSortManga inline (which was O(N*M) due to
/// per-chapter Isar queries).
class LibraryBody extends ConsumerWidget {
  final ItemType itemType;
  final int? categoryId;
  final bool withoutCategories;
  final int downloadFilterType;
  final int unreadFilterType;
  final int startedFilterType;
  final int bookmarkedFilterType;
  final int completedFilterType;
  final int trackingFilterType;
  final bool reverse;
  final bool downloadedChapter;
  final bool continueReaderBtn;
  final bool localSource;
  final bool language;
  final DisplayType displayType;
  final Settings settings;
  final bool downloadedOnly;
  final String searchQuery;
  final bool ignoreFiltersOnSearch;
  final List<String> sourceIds;

  const LibraryBody({
    super.key,
    required this.itemType,
    this.categoryId,
    this.withoutCategories = false,
    required this.downloadFilterType,
    required this.unreadFilterType,
    required this.startedFilterType,
    required this.bookmarkedFilterType,
    required this.completedFilterType,
    required this.trackingFilterType,
    required this.reverse,
    required this.downloadedChapter,
    required this.continueReaderBtn,
    required this.localSource,
    required this.language,
    required this.displayType,
    required this.settings,
    required this.downloadedOnly,
    required this.searchQuery,
    required this.ignoreFiltersOnSearch,
    required this.sourceIds,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sortType = ref
        .watch(
          sortLibraryMangaStateProvider(itemType: itemType, settings: settings),
        )
        .index;
    final mangaIdsList = ref.watch(mangasListStateProvider);
    final sourceBadge = ref.watch(librarySourceBadgeProvider);

    final mangaStream = ref.watch(
      libraryCategoryEntriesProvider((
        itemType: itemType,
        categoryId: categoryId,
        withoutCategories: withoutCategories,
      )),
    );

    return mangaStream.when(
      data: (data) {
        // Use the cached filtering provider instead of inline filtering
        final entries = ref.watch(
          filteredLibraryMangaProvider(
            data: data,
            downloadFilterType: downloadFilterType,
            unreadFilterType: unreadFilterType,
            startedFilterType: startedFilterType,
            bookmarkedFilterType: bookmarkedFilterType,
            completedFilterType: completedFilterType,
            trackingFilterType: trackingFilterType,
            sortType: sortType ?? 0,
            downloadedOnly: downloadedOnly,
            searchQuery: searchQuery,
            ignoreFiltersOnSearch: ignoreFiltersOnSearch,
            sourceIds: sourceIds,
            settings: settings,
          ),
        );

        if (entries.isEmpty) {
          return LibraryEmptyState(
            itemType: itemType,
            searchQuery: searchQuery,
            hasEntries: data.isNotEmpty,
          );
        }

        final entriesManga = libraryDisplayOrder(
          entries,
          reverse: reverse,
          sortType: sortType ?? 0,
          settings: settings,
        );
        return RefreshIndicator(
          onRefresh: () async {
            await updateLibrary(
              ref: ref,
              context: context,
              mangaList: data,
              itemType: itemType,
            );
          },
          child: displayType == DisplayType.list
              ? LibraryListViewWidget(
                  entriesManga: entriesManga,
                  continueReaderBtn: continueReaderBtn,
                  downloadedChapter: downloadedChapter,
                  language: language,
                  mangaIdsList: mangaIdsList,
                  localSource: localSource,
                  settings: settings,
                )
              : LibraryGridViewWidget(
                  entriesManga: entriesManga,
                  isCoverOnlyGrid: !(displayType == DisplayType.compactGrid),
                  isComfortableGrid: displayType == DisplayType.comfortableGrid,
                  continueReaderBtn: continueReaderBtn,
                  downloadedChapter: downloadedChapter,
                  language: language,
                  sourceBadge: sourceBadge,
                  mangaIdsList: mangaIdsList,
                  localSource: localSource,
                  itemType: itemType,
                  settings: settings,
                ),
        );
      },
      error: (error, _) => ErrorState(detail: error.toString()),
      loading: () => displayType == DisplayType.list
          ? ListView(
              physics: const NeverScrollableScrollPhysics(),
              children: [for (var i = 0; i < 8; i++) const ShioriSkeletonRow()],
            )
          : CoverGridSkeleton(
              gridSize: ref.watch(
                libraryGridSizeStateProvider(itemType: itemType),
              ),
              childAspectRatio: displayType == DisplayType.comfortableGrid
                  ? 0.642
                  : 0.69,
            ),
    );
  }
}

/// What the library shows when nothing is left to list.
///
/// A search or a filter that matches nothing is not an empty library; it
/// says which it is, and each leads somewhere it can: an empty library to
/// the sources for this media, a search to global search with the same
/// words. A filter alone has nowhere better to go than the filter button.
class LibraryEmptyState extends ConsumerWidget {
  final ItemType itemType;
  final String searchQuery;

  /// Whether the library (or the tab) has entries before search and filters.
  final bool hasEntries;

  const LibraryEmptyState({
    super.key,
    required this.itemType,
    required this.searchQuery,
    required this.hasEntries,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = l10nLocalizations(context)!;
    final narrowed = searchQuery.isNotEmpty || hasEntries;
    final query = searchQuery.trim();
    if (!narrowed) {
      return ShioriEmptyState(
        icon: Symbols.collections_bookmark_rounded,
        title: l10n.empty_library,
        message: l10n.empty_library_hint,
        actionLabel: l10n.browse,
        onAction: () {
          ref
              .read(browseInitialTabProvider.notifier)
              .request(BrowseTab(itemType, BrowseTabKind.sources));
          context.go('/browse');
        },
      );
    }
    return ShioriEmptyState(
      icon: Symbols.search_off_rounded,
      title: l10n.no_result,
      // Pushed, so Back returns to the library with its search intact.
      actionLabel: query.isEmpty ? null : l10n.search_all_sources,
      onAction: query.isEmpty
          ? null
          : () => context.push('/globalSearch', extra: (query, itemType)),
    );
  }
}

/// Badge showing the number of items in a category tab.
///
/// Uses the cached filtering provider for consistent results without
/// re-running the filter logic.
class CategoryBadge extends ConsumerWidget {
  final ItemType itemType;
  final int categoryId;
  final int downloadFilterType;
  final int unreadFilterType;
  final int startedFilterType;
  final int bookmarkedFilterType;
  final int completedFilterType;
  final int trackingFilterType;
  final Settings settings;
  final bool downloadedOnly;
  final String searchQuery;
  final bool ignoreFiltersOnSearch;
  final List<String> sourceIds;

  const CategoryBadge({
    super.key,
    required this.itemType,
    required this.categoryId,
    required this.downloadFilterType,
    required this.unreadFilterType,
    required this.startedFilterType,
    required this.bookmarkedFilterType,
    required this.completedFilterType,
    required this.trackingFilterType,
    required this.settings,
    required this.downloadedOnly,
    required this.searchQuery,
    required this.ignoreFiltersOnSearch,
    required this.sourceIds,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mangas = ref.watch(
      libraryCategoryEntriesProvider((
        itemType: itemType,
        categoryId: categoryId,
        withoutCategories: false,
      )),
    );
    final sortType = ref
        .watch(
          sortLibraryMangaStateProvider(itemType: itemType, settings: settings),
        )
        .index;

    return mangas.when(
      data: (data) {
        final filtered = ref.watch(
          filteredLibraryMangaProvider(
            data: data,
            downloadFilterType: downloadFilterType,
            unreadFilterType: unreadFilterType,
            startedFilterType: startedFilterType,
            bookmarkedFilterType: bookmarkedFilterType,
            completedFilterType: completedFilterType,
            trackingFilterType: trackingFilterType,
            sortType: sortType ?? 0,
            downloadedOnly: downloadedOnly,
            searchQuery: searchQuery,
            ignoreFiltersOnSearch: ignoreFiltersOnSearch,
            sourceIds: sourceIds,
            settings: settings,
          ),
        );
        // The gap lives here so a tab with no badge keeps no trailing space.
        return Padding(
          padding: const EdgeInsetsDirectional.only(start: ShioriSpace.s4),
          child: EntryBadgeChip(label: filtered.length.toString()),
        );
      },
      error: (error, _) => const SizedBox.shrink(),
      loading: () => const SizedBox.shrink(),
    );
  }
}
