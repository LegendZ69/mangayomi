import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/koharu/local_linked_chapter_tile.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_selection_reset_scope.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_quick_filters.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/library_screen.dart';
import 'package:mangayomi/modules/library/providers/library_filter_provider.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/modules/main_view/app_shortcuts.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/modules/manga/detail/chapter_bulk_actions.dart';
import 'package:mangayomi/modules/manga/detail/detail_overflow_actions.dart';
import 'package:mangayomi/modules/manga/detail/providers/isar_providers.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/manga/detail/tv/tv_anime_detail_view.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_filter_sort_bottom_sheet.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_app_bar.dart';
import 'package:mangayomi/modules/manga/detail/widgets/detail_banner.dart';
import 'package:mangayomi/modules/manga/detail/widgets/manga_info_header.dart';
import 'package:mangayomi/modules/manga/detail/widgets/split_chapters_dialog.dart';
import 'package:mangayomi/modules/manga/detail/widgets/chapter_list_tile_widget.dart';
import 'package:mangayomi/modules/manga/download/providers/download_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/modules/widgets/bottom_select_bar.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';
import 'package:mangayomi/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/riverpod.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:mangayomi/modules/manga/detail/widgets/read_action.dart';
import 'package:mangayomi/modules/more/providers/incognito_mode_state_provider.dart';

class MangaDetailView extends ConsumerStatefulWidget {
  final Widget? titleDescription;
  final List<Color>? backButtonColors;
  final Widget? action;
  final Manga? manga;
  final bool sourceExist;
  final Function(bool) checkForUpdate;
  final ItemType itemType;

  const MangaDetailView({
    super.key,
    this.titleDescription,
    this.backButtonColors,
    this.action,
    required this.sourceExist,
    required this.manga,
    required this.checkForUpdate,
    required this.itemType,
  });

  @override
  ConsumerState<MangaDetailView> createState() => _MangaDetailViewState();
}

class _MangaDetailViewState extends ConsumerState<MangaDetailView>
    with TickerProviderStateMixin {
  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()
      ..addListener(() {
        ref.read(offetProvider.notifier).state = _scrollController.offset;
      });
    if (!isLocalArchive) {
      _localMangasSub = mangaRepository
          .watchLocalByItemType(widget.itemType)
          .listen((mangas) {
            if (!mounted) return;
            setState(() {
              _localMangas = mangas;
            });
          });
    }
  }

  @override
  void dispose() {
    _localMangasSub?.cancel();
    _chapterSearchController.dispose();
    _chapterSearchFocus.dispose();
    _scrollController.dispose();
    _listController.dispose();
    super.dispose();
  }

  /// One-time notice (per screen open) when some chapters have no
  /// detectable number — sort/dedup can't place them reliably.
  void _notifyUnrecognizedChapterNumbers() {
    if (_shownUnrecognizedNotice) return;
    final count = widget.manga!.unrecognizedChapterNumberCount();
    if (count == 0) return;
    _shownUnrecognizedNotice = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l10n = l10nLocalizations(context)!;
      botToast(l10n.unrecognized_chapter_numbers(count), second: 5);
    });
  }

  // One per page visit, so it must go with the page: the banner and the app
  // bar watch it for as long as the page is up.
  final offetProvider = StateProvider(() => 0.0, isAutoDispose: true);
  bool _shownUnrecognizedNotice = false;
  late final ScrollController _scrollController;

  /// Lets "Current chapter" scroll a list of a thousand chapters to the one
  /// being read, without laying out everything in between.
  final _listController = ListController();
  StreamSubscription<List<Manga>>? _localMangasSub;
  List<Manga> _localMangas = const [];
  final TextEditingController _chapterSearchController =
      TextEditingController();
  final FocusNode _chapterSearchFocus = FocusNode();
  bool _chapterSearchOpen = false;
  int _localFilterState = 0; // 0: all, 1: local/Koharu only, 2: hide local

  /// Scrolls to [chapter] in [chapters], or does nothing when it is not in
  /// the list as filtered now.
  void _jumpTo(
    List<Chapter> chapters,
    Chapter chapter, {
    int leadingLocalCount = 0,
  }) {
    final index = chapters.indexWhere((c) => c.id == chapter.id);
    if (index < 0) return;
    _listController.animateToItem(
      // The header is the list's first item, followed by any linked local rows.
      index: index + 1 + leadingLocalCount,
      scrollController: _scrollController,
      alignment: 0.3,
      duration: (_) => ShioriMotion.of(context, ShioriMotion.enter),
      curve: (_) => ShioriMotion.enterCurve,
    );
  }

  late final isLocalArchive = widget.manga!.isLocalArchive ?? false;

  /// The detail overflow actions, shared by the popup menu off-TV and the
  /// centred TV menu.
  Future<void> _onDetailOverflow(int value) => handleDetailOverflowAction(
    value: value,
    context: context,
    ref: ref,
    manga: widget.manga!,
    isLocalArchive: isLocalArchive,
    checkForUpdate: widget.checkForUpdate,
  );

  /// The chapters as listed now, for the keyboard's Select all.
  List<Chapter> _shownChapters = const [];

  /// The desktop keys, while this page is on show.
  void _onAppShortcut(AppShortcut shortcut) {
    final selecting = ref.read(isLongPressedStateProvider);
    switch (shortcut) {
      case AppShortcut.escape:
        // As the selection bar's cross.
        if (selecting) {
          ref.read(chaptersListStateProvider.notifier).clear();
          ref.read(isLongPressedStateProvider.notifier).update(false);
        } else if (_chapterSearchOpen) {
          setState(() {
            _chapterSearchOpen = false;
            _chapterSearchController.clear();
          });
        }
      case AppShortcut.refresh:
        // The menu's Refresh, which a local archive does not offer.
        if (!isLocalArchive) widget.checkForUpdate(true);
      case AppShortcut.selectAll:
        // As the selection bar's Select all.
        for (final chapter in _shownChapters) {
          ref.read(chaptersListStateProvider.notifier).selectAll(chapter);
        }
      case AppShortcut.find:
        setState(() => _chapterSearchOpen = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _chapterSearchFocus.requestFocus();
        });
      case AppShortcut.back ||
          AppShortcut.settings ||
          AppShortcut.showShortcuts:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    listenAppShortcuts(context, ref, _onAppShortcut);
    // On Android TV, anime gets a dedicated d-pad split detail (info left,
    // episodes right). Manga/novel and phones/desktop keep the classic detail.
    if (isTv && widget.itemType == ItemType.anime) {
      return TvAnimeDetailView(manga: widget.manga!);
    }
    // Watch all sort/filter providers so the list rebuilds whenever
    // the user changes settings in _showDraggableMenu().
    ref.watch(scanlatorsFilterStateProvider(widget.manga!));
    ref.watch(sortChapterStateProvider(mangaId: widget.manga!.id!));
    ref.watch(chapterFilterUnreadStateProvider(mangaId: widget.manga!.id!));
    ref.watch(chapterFilterBookmarkedStateProvider(mangaId: widget.manga!.id!));
    ref.watch(chapterFilterDownloadedStateProvider(mangaId: widget.manga!.id!));
    final chapters = ref.watch(
      getChaptersStreamProvider(mangaId: widget.manga!.id!),
    );
    // The list is built from the series' chapter link, which Isar loads once
    // per Manga object: a chapter written without its series (a local chapter
    // deleted, a sync) would stay listed as it was until the page reopens.
    ref.listen(getChaptersStreamProvider(mangaId: widget.manga!.id!), (
      previous,
      next,
    ) {
      // The first delivery is what the link just loaded.
      if (previous?.hasValue != true || !next.hasValue) return;
      // The query also fires for other series' chapters, and for this page's
      // own writes, made to the listed objects: nothing to reload then.
      final listed = {
        for (final chapter in widget.manga!.chapters)
          chapter.id: chapter.updatedAt,
      };
      final delivered = next.requireValue;
      if (delivered.length == listed.length &&
          delivered.every(
            (chapter) =>
                listed.containsKey(chapter.id) &&
                listed[chapter.id] == chapter.updatedAt,
          )) {
        return;
      }
      widget.manga!.chapters.loadSync();
      // The selection holds the replaced objects: acting on them would write
      // stale rows back, or bring a deleted one back.
      if (ref.read(chaptersListStateProvider).isNotEmpty) {
        ref.read(isLongPressedStateProvider.notifier).update(false);
        ref.read(chaptersListStateProvider.notifier).clear();
      }
    });
    return ChapterSelectionResetScope(
      child: chapters.when(
        data: (_) {
          List<Chapter> chapters = widget.manga!.getSortedFilteredChapters();
          ref.read(chaptersListttStateProvider.notifier).set(chapters);
          _notifyUnrecognizedChapterNumbers();
          return _buildWidget(chapters: chapters);
        },
        error: (Object error, StackTrace stackTrace) {
          return ErrorState(detail: error.toString());
        },
        loading: () {
          return _buildWidget(chapters: widget.manga!.chapters.toList());
        },
      ),
    );
  }

  Future<void> _downloadChaptersWithDestination(
    BuildContext context,
    List<Chapter> chapters,
  ) async {
    final chaptersToDownload = chapters.where((chapter) {
      final entry = downloadRepository.getByChapterId(chapter.id);
      return entry == null || !entry.isDownload!;
    }).toList();
    if (chaptersToDownload.isEmpty) return;

    for (final chapter in chaptersToDownload) {
      await downloadRepository.enqueue(chapter);
    }
    if (!mounted) return;
    ref.invalidate(processDownloadsProvider());
    ref.read(processDownloadsProvider());
  }

  Widget _buildWidget({required List<Chapter> chapters}) {
    final koharuSettings =
        ref.watch(koharuSettingsProvider).asData?.value ??
        const KoharuSettings();
    final koharuProjects = isDesktop && widget.itemType == ItemType.manga
        ? (ref.watch(koharuProjectsProvider).asData?.value ?? const [])
        : const <KoharuProjectInfo>[];
    final allLinkedLocal = !isLocalArchive
        ? collectLinkedLocalChapters(
            onlineManga: widget.manga!,
            allMangas: _localMangas,
            koharuProjects: koharuProjects,
            settings: koharuSettings,
            matcher: ref.read(koharuMatcherProvider),
          )
        : const <LocalLinkedChapter>[];

    final searchQuery = _chapterSearchController.text.trim().toLowerCase();
    final unreadFilter = ref.watch(
      chapterFilterUnreadStateProvider(mangaId: widget.manga!.id!),
    );
    final bookmarkedFilter = ref.watch(
      chapterFilterBookmarkedStateProvider(mangaId: widget.manga!.id!),
    );

    final visibleLinkedLocal = _localFilterState == 2
        ? const <LocalLinkedChapter>[]
        : allLinkedLocal.where((item) {
            if (unreadFilter == 1 && item.isRead) return false;
            if (unreadFilter == 2 && !item.isRead) return false;
            if (bookmarkedFilter == 1 && !item.isBookmarked) return false;
            if (bookmarkedFilter == 2 && item.isBookmarked) return false;
            if (searchQuery.isNotEmpty) {
              final matchesTitle = item.title.toLowerCase().contains(
                searchQuery,
              );
              final matchesBadge = item.badgeLabel.toLowerCase().contains(
                searchQuery,
              );
              if (!matchesTitle && !matchesBadge) return false;
            }
            return true;
          }).toList();

    final visibleOnlineChapters = _localFilterState == 1
        ? const <Chapter>[]
        : (searchQuery.isEmpty
              ? chapters
              : chapters.where((c) {
                  final name = (c.name ?? '').toLowerCase();
                  final scanlator = (c.scanlator ?? '').toLowerCase();
                  final desc = (c.description ?? '').toLowerCase();
                  return name.contains(searchQuery) ||
                      scanlator.contains(searchQuery) ||
                      desc.contains(searchQuery);
                }).toList());

    final totalDisplayedCount =
        visibleLinkedLocal.length + visibleOnlineChapters.length;

    _shownChapters = visibleOnlineChapters;
    final chapterList = ref.watch(chaptersListStateProvider);
    final current = resumeChapterFor(
      widget.manga!,
      incognito: ref.watch(incognitoModeStateProvider),
    );
    final onJumpToCurrent =
        current != null &&
            visibleOnlineChapters.any((c) => c.id == current.id)
        ? () => _jumpTo(
            visibleOnlineChapters,
            current,
            leadingLocalCount: visibleLinkedLocal.length,
          )
        : null;
    final isLongPressed = ref.watch(isLongPressedStateProvider);

    Widget buildChapterFilters() {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ChapterQuickFilters(
            manga: widget.manga!,
            onMore: _showDraggableMenu,
            localChapterCount: allLinkedLocal.length,
            localFilterState: _localFilterState,
            onCycleLocalFilter: allLinkedLocal.isNotEmpty
                ? () => setState(
                    () => _localFilterState = (_localFilterState + 1) % 3,
                  )
                : null,
            searchOpen: _chapterSearchOpen,
            onToggleSearch: () {
              setState(() {
                _chapterSearchOpen = !_chapterSearchOpen;
                if (!_chapterSearchOpen) {
                  _chapterSearchController.clear();
                }
              });
              if (_chapterSearchOpen) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _chapterSearchFocus.requestFocus();
                });
              }
            },
          ),
          if (_chapterSearchOpen)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                ShioriSpace.s16,
                ShioriSpace.s8,
                ShioriSpace.s16,
                ShioriSpace.s4,
              ),
              child: TextField(
                controller: _chapterSearchController,
                focusNode: _chapterSearchFocus,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Symbols.search_rounded),
                  hintText: 'Search chapters...',
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Symbols.close_rounded),
                    onPressed: () {
                      setState(() {
                        if (_chapterSearchController.text.isNotEmpty) {
                          _chapterSearchController.clear();
                        } else {
                          _chapterSearchOpen = false;
                        }
                      });
                    },
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Stack(
      children: [
        DetailBanner(manga: widget.manga!, offsetProvider: offetProvider),
        Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: DetailAppBar(
            manga: widget.manga!,
            itemType: widget.itemType,
            isLocalArchive: isLocalArchive,
            chapters: visibleOnlineChapters,
            offsetProvider: offetProvider,
            onDownload: _downloadChaptersWithDestination,
            onShowFilterMenu: _showDraggableMenu,
            onOverflowAction: _onDetailOverflow,
          ),
          body: SafeArea(
            child: Row(
              children: [
                if (context.isTablet)
                  SizedBox(
                    width: context.width(0.5),
                    height: context.height(1),
                    child: SingleChildScrollView(
                      child: MangaInfoHeader(
                        manga: widget.manga!,
                        isLocalArchive: isLocalArchive,
                        titleDescription: widget.titleDescription!,
                        action: widget.action!,
                        chapterLength: totalDisplayedCount,
                        onJumpToCurrent: onJumpToCurrent,
                      ),
                    ),
                  ),
                Expanded(
                  child: Scrollbar(
                    interactive: true,
                    thickness: 12,
                    radius: const Radius.circular(ShioriShape.card),
                    controller: _scrollController,
                    child: CustomScrollView(
                      controller: _scrollController,
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.only(top: 0, bottom: 60),
                          sliver: SuperSliverList.builder(
                            listController: _listController,
                            itemCount: totalDisplayedCount + 1,
                            itemBuilder: (context, index) {
                              final l10n = l10nLocalizations(context)!;
                              int finalIndex = index - 1;
                              if (index == 0) {
                                return context.isTablet
                                    ? Column(
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.all(
                                              ShioriSpace.s8,
                                            ),
                                            child: Row(
                                              // The buttons shrink rather
                                              // than overflow the half-window
                                              // pane, and sit at its end.
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: [
                                                Container(
                                                  color:
                                                      context.shiori.color.ink0,
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal:
                                                              ShioriSpace.s8,
                                                        ),
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Text(
                                                          widget
                                                                      .manga!
                                                                      .itemType !=
                                                                  ItemType.anime
                                                              ? l10n.n_chapters(
                                                                  totalDisplayedCount,
                                                                )
                                                              : l10n.n_episodes(
                                                                  totalDisplayedCount,
                                                                ),
                                                          style: context
                                                              .shiori
                                                              .text
                                                              .section
                                                              .copyWith(
                                                                color: context
                                                                    .shiori
                                                                    .color
                                                                    .fg,
                                                              ),
                                                        ),
                                                        Builder(
                                                          builder: (context) {
                                                            final missing = widget
                                                                .manga!
                                                                .missingChapterCount();
                                                            if (missing <= 0) {
                                                              return const SizedBox.shrink();
                                                            }
                                                            return Text(
                                                              widget.manga!.itemType !=
                                                                      ItemType
                                                                          .anime
                                                                  ? l10n.missing_chapters(
                                                                      missing,
                                                                    )
                                                                  : l10n.missing_episodes(
                                                                      missing,
                                                                    ),
                                                              style: context
                                                                  .shiori
                                                                  .text
                                                                  .meta
                                                                  .copyWith(
                                                                    color: context
                                                                        .shiori
                                                                        .color
                                                                        .error
                                                                        .foreground,
                                                                  ),
                                                            );
                                                          },
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                if (onJumpToCurrent != null ||
                                                    isLocalArchive)
                                                  Flexible(
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        if (onJumpToCurrent !=
                                                            null)
                                                          Flexible(
                                                            child: ShioriButton.quiet(
                                                              icon: Symbols
                                                                  .my_location_rounded,
                                                              label: l10n
                                                                  .current_chapter,
                                                              onPressed:
                                                                  onJumpToCurrent,
                                                            ),
                                                          ),
                                                        if (isLocalArchive)
                                                          Flexible(
                                                            child: ShioriButton.secondary(
                                                              icon: Symbols
                                                                  .add_rounded,
                                                              label:
                                                                  widget
                                                                          .manga!
                                                                          .itemType !=
                                                                      ItemType
                                                                          .anime
                                                                  ? l10n.add_chapters
                                                                  : l10n.add_episodes,
                                                              onPressed: () async {
                                                                final manga =
                                                                    widget
                                                                        .manga;
                                                                if (manga!
                                                                        .source ==
                                                                    "torrent") {
                                                                  addTorrent(
                                                                    context,
                                                                    manga:
                                                                        manga,
                                                                  );
                                                                } else {
                                                                  final splitChapters =
                                                                      manga.itemType ==
                                                                          ItemType
                                                                              .novel
                                                                      ? await showSplitChaptersDialog(
                                                                          context,
                                                                        )
                                                                      : true;
                                                                  if (!context
                                                                      .mounted) {
                                                                    return;
                                                                  }
                                                                  await addLocalChapters(
                                                                    context,
                                                                    manga,
                                                                    splitChapters:
                                                                        splitChapters,
                                                                  );
                                                                }
                                                              },
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          if (isDesktop &&
                                              widget.itemType == ItemType.manga)
                                            KoharuDetailStatusBanner(
                                              manga: widget.manga!,
                                              chapters: chapters,
                                            ),
                                          buildChapterFilters(),
                                          // Fills an empty list below the
                                          // chips, as the phone header does:
                                          // above them, it pushed the chip
                                          // that emptied the list off screen.
                                          if (totalDisplayedCount == 0)
                                            Container(
                                              height: context.height(1),
                                              color: context.shiori.color.ink0,
                                            ),
                                        ],
                                      )
                                    : Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          MangaInfoHeader(
                                            manga: widget.manga!,
                                            isLocalArchive: isLocalArchive,
                                            titleDescription:
                                                widget.titleDescription!,
                                            action: widget.action!,
                                            chapterLength: totalDisplayedCount,
                                            onJumpToCurrent: onJumpToCurrent,
                                            chapterFilters:
                                                buildChapterFilters(),
                                          ),
                                          if (isDesktop &&
                                              widget.itemType == ItemType.manga)
                                            KoharuDetailStatusBanner(
                                              manga: widget.manga!,
                                              chapters: chapters,
                                            ),
                                        ],
                                      );
                              }
                              if (finalIndex < visibleLinkedLocal.length) {
                                return LocalLinkedChapterTile(
                                  entry: visibleLinkedLocal[finalIndex],
                                  hostManga: widget.manga!,
                                  onMutated: () {
                                    if (mounted) setState(() {});
                                  },
                                );
                              }
                              final onlineIndex =
                                  finalIndex - visibleLinkedLocal.length;
                              return ChapterListTileWidget(
                                chapter: visibleOnlineChapters[onlineIndex],
                                manga: widget.manga!,
                                chapterList: chapterList,
                                allChapters: visibleOnlineChapters,
                                sourceExist: widget.sourceExist,
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: Builder(
            builder: (context) {
              final chap = ref.watch(chaptersListStateProvider);
              bool getLength1 = chap.length == 1;
              // Labelled by what the buttons do to the whole selection.
              final bookmarkTarget = bulkChapterTargetBookmarkState(chap);
              final readTarget = bulkChapterTargetReadState(chap);
              final l10n = l10nLocalizations(context)!;
              final downloadedIds =
                  ref.watch(downloadedChapterIdsProvider).asData?.value ??
                  const <int>{};
              final isDownloaded = chap
                  .where((c) => downloadedIds.contains(c.id))
                  .toSet();
              return BottomSelectBar(
                isVisible: isLongPressed,
                actions: [
                  BottomSelectButton(
                    tooltip: bookmarkTarget
                        ? l10n.bookmark
                        : l10n.remove_bookmark,
                    icon: Icon(
                      bookmarkTarget
                          ? Symbols.bookmark_add_rounded
                          : Symbols.bookmark_remove_rounded,
                    ),
                    onPressed: () {
                      final chapters = ref.watch(chaptersListStateProvider);
                      final bookmark = bulkChapterTargetBookmarkState(chapters);
                      final List<Chapter> updatedChapters = [];
                      final now = DateTime.now().millisecondsSinceEpoch;
                      for (var chapter in chapters) {
                        chapter.isBookmarked = bookmark;
                        chapter.updatedAt = now;
                        chapter.manga.value = widget.manga;
                        updatedChapters.add(chapter);
                      }
                      chapterRepository.putAll(updatedChapters);
                      ref
                          .read(isLongPressedStateProvider.notifier)
                          .update(false);
                      ref.read(chaptersListStateProvider.notifier).clear();
                    },
                  ),
                  BottomSelectButton(
                    tooltip: readTarget
                        ? l10n.mark_as_read
                        : l10n.mark_as_unread,
                    icon: Icon(
                      readTarget
                          ? Symbols.done_all_rounded
                          : Symbols.remove_done_rounded,
                    ),
                    onPressed: () {
                      final chapters = ref.watch(chaptersListStateProvider);
                      final markAsRead = bulkChapterTargetReadState(chapters);
                      final List<Chapter> updatedChapters = [];
                      final now = DateTime.now().millisecondsSinceEpoch;
                      Chapter? highestChapter;
                      int highestNum = -1;
                      final recognition = ChapterRecognition();
                      final mangaTitle = widget.manga!.name ?? '';
                      for (var chapter in chapters) {
                        chapter.isRead = markAsRead;
                        if (!chapter.isRead!) chapter.lastPageRead = "1";
                        chapter.updatedAt = now;
                        chapter.manga.value = widget.manga;
                        updatedChapters.add(chapter);
                        if (chapter.isRead!) {
                          final num = recognition.parseEpisodeNumber(
                            mangaTitle,
                            chapter.name ?? '',
                          );
                          if (num > highestNum) {
                            highestNum = num;
                            highestChapter = chapter;
                          }
                        }
                      }
                      highestChapter?.updateTrackChapterRead(ref);
                      chapterRepository.putAllWithManga(
                        updatedChapters,
                        widget.manga!,
                      );
                      ref
                          .read(isLongPressedStateProvider.notifier)
                          .update(false);
                      ref.read(chaptersListStateProvider.notifier).clear();
                    },
                  ),
                  if (getLength1)
                    BottomSelectButton(
                      tooltip: l10n.mark_below_as_read,
                      icon: const Icon(Symbols.done_rounded),
                      onPressed: () {
                        final below = chaptersBelow(chapters, chap.first);
                        if (below.isEmpty) {
                          ref
                              .read(isLongPressedStateProvider.notifier)
                              .update(false);
                          ref.read(chaptersListStateProvider.notifier).clear();
                          return;
                        }
                        final List<Chapter> updatedChapters = [];
                        final now = DateTime.now().millisecondsSinceEpoch;
                        for (final chapter in below) {
                          if (!chapter.isRead!) {
                            chapter.isRead = true;
                            chapter.lastPageRead = "1";
                            chapter.updatedAt = now;
                            chapter.manga.value = widget.manga;
                            updatedChapters.add(chapter);
                          }
                        }
                        // The list may be sorted either way: the row under
                        // the selection is the lowest chapter when ascending.
                        highestNumberedChapter(
                          below,
                          widget.manga!.name ?? '',
                        )?.updateTrackChapterRead(ref);
                        chapterRepository.putAllWithManga(
                          updatedChapters,
                          widget.manga!,
                        );
                        ref
                            .read(isLongPressedStateProvider.notifier)
                            .update(false);
                        ref.read(chaptersListStateProvider.notifier).clear();
                      },
                    ),
                  // If not local archive and not downloaded, show download button
                  if (!isLocalArchive && isDownloaded.isEmpty && !isTv)
                    BottomSelectButton(
                      tooltip: l10n.download,
                      icon: const Icon(Symbols.download_rounded),
                      onPressed: () async {
                        // Leaves selection mode first: queuing takes a write
                        // per chapter, and the page may be gone by its end.
                        final selected = ref.read(chaptersListStateProvider);
                        ref
                            .read(isLongPressedStateProvider.notifier)
                            .update(false);
                        ref.read(chaptersListStateProvider.notifier).clear();
                        await _downloadChaptersWithDestination(
                          context,
                          selected,
                        );
                      },
                    ),
                  if (isDesktop &&
                      widget.itemType == ItemType.manga &&
                      (ref
                              .watch(koharuSettingsProvider)
                              .asData
                              ?.value
                              .enabled ??
                          true))
                    BottomSelectButton(
                      tooltip: 'Send to Better Koharu',
                      icon: const Icon(Symbols.translate_rounded),
                      onPressed: () async {
                        final selected = List<Chapter>.from(
                          ref.read(chaptersListStateProvider),
                        );
                        ref
                            .read(isLongPressedStateProvider.notifier)
                            .update(false);
                        ref.read(chaptersListStateProvider.notifier).clear();
                        if (!context.mounted) return;
                        await showSendChaptersToKoharuDialog(
                          context: context,
                          ref: ref,
                          manga: widget.manga!,
                          chapters: selected,
                        );
                      },
                    ),
                  // show delete button if local archive or downloaded
                  if (isLocalArchive || isDownloaded.isNotEmpty)
                    BottomSelectButton(
                      tooltip: l10n.delete,
                      icon: const Icon(Symbols.delete_rounded),
                      onPressed: () {
                        final selectedChapters = ref.watch(
                          chaptersListStateProvider,
                        );
                        final totalChapters = widget.manga!.chapters.length;
                        final isLastChapters =
                            selectedChapters.length == totalChapters;
                        final isAnime = widget.itemType == ItemType.anime;
                        final entryType = isAnime ? l10n.episode : l10n.chapter;
                        final pluralEntryType = isAnime
                            ? l10n.episodes
                            : l10n.chapters;
                        final mediaType = isAnime ? l10n.anime : l10n.manga;
                        final warningMessage = l10n.last_entry_delete_warning(
                          totalChapters,
                          entryType,
                          pluralEntryType,
                          mediaType,
                        );
                        showDialog(
                          context: context,
                          builder: (context) {
                            return ShioriDialog(
                              title: l10n.delete_chapters,
                              content: isLocalArchive && isLastChapters
                                  ? Text(
                                      warningMessage,
                                      style: TextStyle(
                                        color: context
                                            .shiori
                                            .color
                                            .error
                                            .foreground,
                                      ),
                                    )
                                  : null,
                              actions: [
                                ShioriButton.quiet(
                                  label: l10n.cancel,
                                  onPressed: () => Navigator.pop(context),
                                ),
                                ShioriButton(
                                  label: l10n.delete,
                                  destructive: true,
                                  onPressed: () async {
                                    final navigator = Navigator.of(context);
                                    final container = ProviderScope.containerOf(
                                      context,
                                      listen: false,
                                    );
                                    final targetManga = widget.manga!;
                                    String deletedMangaDir = '';
                                    if (isLocalArchive && isLastChapters) {
                                      targetManga.chapters.loadSync();
                                      deletedMangaDir = await deleteImport(
                                        targetManga,
                                        '',
                                      );
                                      final koharuRes =
                                          await deleteMatchingKoharuProjectForLocalManga(
                                            container: container,
                                            manga: targetManga,
                                          );
                                      if (koharuRes.koharuWasLocked) {
                                        botToast(
                                          koharuRes.error ??
                                              'Matched Koharu project is currently open in Better Koharu. Close it in Koharu to delete.',
                                          tone: ShioriToastTone.warning,
                                          second: 5,
                                        );
                                      }
                                    }
                                    if (isLocalArchive) {
                                      final idsToDelete = selectedChapters
                                          .map((c) => c.id!)
                                          .toList();
                                      await chapterRepository.deleteAll(
                                        idsToDelete,
                                      );
                                    }
                                    for (final chapter in isDownloaded) {
                                      await chapter.deleteDownloadedFiles();
                                    }
                                    if (!mounted) return;
                                    ref
                                        .read(
                                          isLongPressedStateProvider.notifier,
                                        )
                                        .update(false);
                                    ref
                                        .read(
                                          chaptersListStateProvider.notifier,
                                        )
                                        .clear();
                                    navigator.pop();
                                    if (isLocalArchive && isLastChapters) {
                                      navigator.pop();
                                      Future.delayed(
                                        const Duration(milliseconds: 350),
                                        () async {
                                          // Wiped, not just deleted: its
                                          // history, updates and per-series
                                          // settings go with it.
                                          await mangaRepository.wipeMangas([
                                            targetManga,
                                          ]);
                                          if (deletedMangaDir.isNotEmpty) {
                                            deleteDirectoryIfEmptyOrOsJunk(
                                              Directory(deletedMangaDir),
                                            );
                                          }
                                          await sweepImportedCopies();
                                        },
                                      );
                                    }
                                  },
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  void _showDraggableMenu() {
    showChapterFilterSortBottomSheet(
      context: context,
      ref: ref,
      manga: widget.manga!,
      itemType: widget.itemType,
      isLocalArchive: isLocalArchive,
      vsync: this,
    );
  }
}
