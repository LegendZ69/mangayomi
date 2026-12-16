import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/eval/model/filter.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/modules/browse/widgets/extension_server_warning_banner.dart';
import 'package:mangayomi/modules/browse/widgets/source_code_error_banner.dart';
import 'package:mangayomi/modules/more/settings/browse/providers/browse_state_provider.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/modules/koharu/local_source_browser.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/widgets/local_scan_report_sheet.dart';
import 'package:mangayomi/modules/main_view/app_shortcuts.dart';
import 'package:mangayomi/modules/manga/home/providers/state_provider.dart';
import 'package:mangayomi/modules/manga/home/widget/filter_widget.dart';
import 'package:mangayomi/modules/widgets/listview_widget.dart';
import 'package:mangayomi/modules/widgets/progress_center.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/get_filter_list.dart';
import 'package:mangayomi/services/get_latest_updates.dart';
import 'package:mangayomi/services/get_popular.dart';
import 'package:mangayomi/services/get_source_baseurl.dart';
import 'package:mangayomi/services/search.dart';
import 'package:mangayomi/services/supports_latest.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi/modules/library/widgets/search_text_form_field.dart';
import 'package:mangayomi/modules/manga/home/widget/manga_home_image_card.dart';
import 'package:mangayomi/modules/manga/home/widget/mangas_card_selector.dart';
import 'package:mangayomi/modules/manga/home/widget/saved_searches_sheet.dart';
import 'package:mangayomi/modules/widgets/cover_grid_skeleton.dart';
import 'package:mangayomi/modules/widgets/gridview_widget.dart';
import 'package:mangayomi/utils/item_type_localization.dart';
import 'package:marquee/marquee.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:mangayomi/modules/widgets/tv_menu.dart';
import 'package:mangayomi/utils/platform_utils.dart';

class MangaHomeScreen extends ConsumerStatefulWidget {
  final Source source;
  final bool isSearch;
  final bool isLatest;
  final String query;

  /// A genre to browse: picked in the source's filters when it has that one,
  /// searched for as text otherwise.
  final String? genre;
  const MangaHomeScreen({
    required this.source,
    this.query = "",
    this.isSearch = false,
    this.isLatest = false,
    this.genre,
    super.key,
  });

  @override
  ConsumerState<MangaHomeScreen> createState() => _MangaHomeScreenState();
}

class TypeMangaSelector {
  final IconData icon;
  final String title;
  TypeMangaSelector(this.icon, this.title);
}

class _MangaHomeScreenState extends ConsumerState<MangaHomeScreen> {
  bool _isLoading = false;
  final ScrollController _scrollController = ScrollController();
  int _fullDataLength = 50;
  int _page = 1;
  bool _hasNextPage = true;
  late int _selectedIndex = widget.isLatest
      ? 1
      : widget.isSearch
      ? 2
      : 0;
  late Source source = widget.source;
  late bool isLocal = source.name == "local" && source.lang == "";
  late List<dynamic> filters = isLocal ? [] : getFilterList(source: source);
  final List<MManga> _mangaList = [];

  /// Bumped when a refresh starts the list again. A next page asked for
  /// before that lands later, and is dropped: added to the emptied list, it
  /// would stand in for page 1, which is only added while the list is empty.
  int _listGeneration = 0;
  late StreamSubscription<List<Manga>> _mangaStreamSub;
  Map<String, Manga> _libraryIndex = {};

  /// Snapshot of local catalog identities (`id`, `name`) from the last stream
  /// event so additions, removals (e.g. via scan report "Remove"), and renames
  /// immediately refresh the Local source view without resetting scroll on
  /// favorite toggles.
  List<(int?, String?)>? _localCatalogKey;
  int _activeRescans = 0;
  List<TypeMangaSelector> _types(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    return [
      TypeMangaSelector(Symbols.local_fire_department_rounded, l10n.popular),
      TypeMangaSelector(Symbols.new_releases_rounded, l10n.latest),
      TypeMangaSelector(Symbols.filter_list_rounded, l10n.filter),
    ];
  }

  /// Extensions pass entries through as scraped. One without a name has
  /// nothing to title its card with nor to open, as in global search.
  Iterable<MManga> _named(List<MManga> list) =>
      list.where((m) => m.name != null);

  Future<MPages?> _loadMore() async {
    MPages? mangaRes;
    final generation = _listGeneration;
    if (_isLoading) {
      if (source.isFullData!) {
        await Future.delayed(const Duration(milliseconds: 500));
        if (generation != _listGeneration) return null;
        _fullDataLength = _fullDataLength + 50;
        // All of it came with page 1: there is no page to fetch.
        return null;
      } else {
        // The same lists as [build] shows: the search field open with
        // nothing typed in it still shows Popular or Latest.
        if (_selectedIndex == 0 && _query.isEmpty) {
          mangaRes = await ref.read(
            getPopularProvider(source: source, page: _page + 1).future,
          );
        } else if (_selectedIndex == 1 && _query.isEmpty) {
          mangaRes = await ref.read(
            getLatestUpdatesProvider(source: source, page: _page + 1).future,
          );
        } else if (_selectedIndex == 2 && (_isSearch && _query.isNotEmpty) ||
            _isFiltering) {
          mangaRes = await ref.read(
            searchProvider(
              source: source,
              query: _query,
              page: _page + 1,
              filterList: filters,
            ).future,
          );
        }
      }
      // Refreshed meanwhile: neither the page count nor the list is this
      // page's any more (see [_listGeneration]).
      if (generation != _listGeneration || mangaRes == null) return null;
      if (mangaRes.list.isNotEmpty) {
        if (mounted) {
          setState(() {
            _page = _page + 1;
            _hasNextPage = mangaRes!.hasNextPage;
          });
        }
      } else if (!mangaRes.hasNextPage && mounted) {
        // An empty page that says it is the last one is the end as well:
        // skipping it asked the source for the same page again on every
        // scroll.
        setState(() => _hasNextPage = false);
      }
    }

    return mangaRes;
  }

  @override
  void initState() {
    super.initState();
    _openOnGenre();
    _scrollController.addListener(_onScroll);
    _mangaStreamSub =
        (isLocal
                ? mangaRepository.watchLocalByItemType(source.itemType)
                : mangaRepository.watchBySourceAndLang(
                    source.name,
                    source.lang,
                  ))
            .listen((mangas) {
              if (!mounted) return;
              final nextIndex = <String, Manga>{};
              for (final m in mangas.where(
                (e) => e.sourceId == null || e.sourceId == source.id,
              )) {
                if (m.name == null) continue;
                final existing = nextIndex[m.name!];
                // Prefer the record with the lower id (first inserted = real entry).
                // Guards against pre-existing duplicate records in the DB.
                if (existing == null || m.id! < existing.id!) {
                  nextIndex[m.name!] = m;
                }
              }
              if (isLocal) {
                final nextCatalogKey = _localCatalogSignature(mangas);
                final catalogChanged =
                    _localCatalogKey != null &&
                    !listEquals(_localCatalogKey, nextCatalogKey);
                _localCatalogKey = nextCatalogKey;
                if (catalogChanged && _activeRescans == 0) {
                  _invalidateLocalPages();
                  setState(() {
                    _libraryIndex = nextIndex;
                    _startListAgain();
                  });
                  return;
                }
              }
              setState(() {
                _libraryIndex = nextIndex;
              });
            });
  }

  List<(int?, String?)> _localCatalogSignature(List<Manga> mangas) {
    final entries = [for (final m in mangas) (m.id, m.name)];
    entries.sort((a, b) => (a.$1 ?? -1).compareTo(b.$1 ?? -1));
    return entries;
  }

  void _invalidateLocalPages() {
    for (var page = 1; page <= _page; page++) {
      ref.invalidate(getPopularProvider(source: source, page: page));
      ref.invalidate(getLatestUpdatesProvider(source: source, page: page));
      ref.invalidate(
        searchProvider(
          source: source,
          query: _query,
          page: page,
          filterList: filters,
        ),
      );
    }
  }

  @override
  void dispose() {
    _mangaStreamSub.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _textEditingController.dispose();
    _searchFieldFocus.dispose();
    _postSearchFocus.dispose();
    super.dispose();
  }

  /// How far from the end the next page starts loading, so it is there by
  /// the time the reader reaches it. Waiting for the exact end made a fling
  /// stop short of it and left the reader on a "Load more" button.
  static const _prefetchDistance = 600.0;

  void _onScroll() {
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - _prefetchDistance) {
      if (_mangaList.isNotEmpty &&
          _hasNextPage &&
          !_isLoading &&
          !(_getManga?.isLoading ?? false)) {
        _loadNextPage();
      }
    }
  }

  /// Fetches the next page and adds it to the list. Whatever comes of it,
  /// a failure or no page at all, the spinner gives way to "Load more"
  /// again: left on, it blocked every later page until the page was left.
  void _loadNextPage() {
    final generation = _listGeneration;
    setState(() => _isLoading = true);
    _loadMore()
        .then((value) {
          if (mounted && value != null) {
            setState(() => _mangaList.addAll(_named(value.list)));
          }
        })
        .catchError((Object e, StackTrace s) {
          toastError(e, stack: s, source: 'source_next_page');
        })
        .whenComplete(() {
          // A refresh meanwhile reset it, and may be loading a page itself.
          if (mounted && generation == _listGeneration) {
            setState(() => _isLoading = false);
          }
        });
  }

  Future<void> _promptSaveSearch() async {
    await showSaveSearchPrompt(
      context: context,
      ref: ref,
      source: source,
      query: _query,
    );
  }

  void _showSavedSearches() {
    showSavedSearchesSheet(
      context: context,
      source: source,
      onSelect: _runSavedSearch,
    );
  }

  Future<void> _startServerAndRetry() async {
    if (await startExtensionServer(context) && mounted) _retry();
  }

  void _openSourceInWebView() {
    final baseUrl = ref.read(sourceBaseUrlProvider(source: source));
    context.push(
      "/mangawebview",
      extra: {
        'url': baseUrl,
        'sourceId': source.id.toString(),
        'title': '',
        "hasCloudFlare": source.hasCloudflare ?? false,
      },
    );
  }

  /// Fetches again whatever the screen shows: a search or filter, the
  /// latest, or the popular list.
  void _retry() {
    if (_selectedIndex == 2 && (_isSearch && _query.isNotEmpty) ||
        _isFiltering) {
      ref.invalidate(
        searchProvider(
          source: source,
          query: _query,
          page: 1,
          filterList: filters,
        ),
      );
    } else if (_selectedIndex == 1 && _query.isEmpty) {
      ref.invalidate(getLatestUpdatesProvider(source: source, page: 1));
    } else if (_selectedIndex == 0 && _query.isEmpty) {
      ref.invalidate(getPopularProvider(source: source, page: 1));
    }
  }

  /// Back to the popular list, the search closed.
  void _leaveSearch() {
    _isSearch = false;
    _query = "";
    _isFiltering = false;
    _selectedIndex = 0;
    _page = 1;
    _textEditingController.clear();
    _mangaList.clear();
  }

  /// Cmd/Ctrl+R or F5: the list from its first page again. Emptied, as the
  /// list is only filled while empty; the local source reads its folders.
  void _refresh() {
    if (isLocal) {
      unawaited(_rescanLocalFolders());
      return;
    }
    _retry();
    setState(_startListAgain);
  }

  /// The list emptied, to be filled from page 1 again. A next page still on
  /// its way is left to land and be dropped, so a new one may be asked for.
  void _startListAgain() {
    _listGeneration++;
    _mangaList.clear();
    _page = 1;
    _hasNextPage = true;
    _isLoading = false;
  }

  /// The desktop keys, while this page is on show.
  void _onAppShortcut(AppShortcut shortcut) {
    switch (shortcut) {
      case AppShortcut.find:
        if (!_isSearch) setState(() => _isSearch = true);
      case AppShortcut.escape:
        // Closes the search, whatever it holds; leaving the page is Back's.
        if (_isSearch) setState(_leaveSearch);
      case AppShortcut.refresh:
        _refresh();
      case AppShortcut.back ||
          AppShortcut.selectAll ||
          AppShortcut.settings ||
          AppShortcut.showShortcuts:
        break;
    }
  }

  /// Reads the local folders again, then lists what they hold now.
  Future<void> _rescanLocalFolders() async {
    _activeRescans++;
    try {
      await runLocalScanWithReport(ref);
    } finally {
      _activeRescans--;
      if (mounted && _activeRescans == 0) {
        // The first page of whichever list is shown, and the pages loaded after
        // it: all were read before the scan.
        _invalidateLocalPages();
        setState(_startListAgain);
      }
    }
  }

  void _openOnGenre() {
    final genre = widget.genre;
    if (genre == null) return;
    _selectedIndex = 2;
    if (selectGenreFilter(filters, genre)) {
      _isFiltering = true;
    } else {
      _isSearch = true;
      _query = genre;
      _textEditingController.text = genre;
    }
  }

  void _runSavedSearch(String query) {
    _mangaList.clear();
    _textEditingController.text = query;
    setState(() {
      _isSearch = true;
      _selectedIndex = 2;
      _query = query;
      _page = 1;
    });
  }

  // A query opens the page on a search only with [MangaHomeScreen.isSearch]:
  // global search passes a blank one along with false, and kept, it matched
  // none of the lists [build] shows.
  late final _textEditingController = TextEditingController(
    text: widget.isSearch ? widget.query : "",
  );
  // TV search focus flow: opening search puts focus on the field; submitting
  // hands focus to the next button in the row, so it never reverts to Popular /
  // Latest (which, on revert, would re-select and close the search field).
  final _searchFieldFocus = FocusNode();
  final _postSearchFocus = FocusNode();
  late String _query = widget.isSearch ? widget.query : "";
  late bool _isSearch = widget.isSearch;
  AsyncValue<MPages?>? _getManga;
  int _length = 0;
  bool _isFiltering = false;
  late final supportsLatest = isLocal
      ? true
      : ref.watch(supportsLatestProvider(source: source));
  late final filterList = isLocal ? [] : getFilterList(source: source);
  Future<void> _onSourceOverflow(int value) async {
    if (value == 0) {
      final baseUrl = ref.read(sourceBaseUrlProvider(source: source));
      final data = {
        'url': baseUrl,
        'sourceId': source.id.toString(),
        'title': '',
      };
      if (mounted) context.push("/mangawebview", extra: data);
    } else {
      final res = await context.push('/extension_detail', extra: source);
      _reloadSource(res as Source?);
    }
  }

  /// Takes the source as the page opened from here left it: [returned], or
  /// else its row. Its settings and its code are saved there as they change,
  /// and the page can be left without a result (Android back, an edge swipe,
  /// the mouse's back button), which kept the old ones running here.
  void _reloadSource([Source? returned]) {
    final fresh =
        returned ??
        (source.id == null ? null : sourceRepository.getById(source.id!));
    // Uninstalled from the page: its row has no code left, which would only
    // turn this screen into an error, so the one it runs is kept.
    if (returned == null && !(fresh?.isAdded ?? false)) return;
    if (fresh != null && mounted) setState(() => source = fresh);
  }

  @override
  Widget build(BuildContext context) {
    listenAppShortcuts(context, ref, _onAppShortcut);
    final l10n = context.l10n;
    final displayType = ref.watch(mangaHomeDisplayTypeStateProvider);
    final displayTypeIcon = switch (displayType) {
      DisplayType.comfortableGrid ||
      DisplayType.compactGrid => Symbols.view_module_rounded,
      _ => Symbols.view_list_rounded,
    };
    if (isLocal) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            "${context.l10n.local_source} ${source.itemType.localized(context.l10n)}",
          ),
          actions: [
            IconButton(
              tooltip: l10n.rescan_local_folder,
              splashRadius: 20,
              onPressed: _rescanLocalFolders,
              icon: const Icon(Symbols.folder_managed_rounded),
            ),
            ShioriMenuButton(
              icon: displayTypeIcon,
              tooltip: l10n.display_mode,
              items: [
                for (final (type, label) in [
                  (DisplayType.comfortableGrid, l10n.comfortable_grid),
                  (DisplayType.compactGrid, l10n.compact_grid),
                  (DisplayType.list, l10n.list),
                ])
                  ShioriMenuItem(
                    label: label,
                    checked: displayType == type,
                    onSelected: () => ref
                        .read(mangaHomeDisplayTypeStateProvider.notifier)
                        .setMangaHomeDisplayType(type),
                  ),
              ],
            ),
          ],
        ),
        body: LocalSourceBrowserBody(
          itemType: source.itemType,
          initialQuery: widget.query,
          initialLatest: widget.isLatest,
        ),
      );
    }
    if (_selectedIndex == 2 && (_isSearch && _query.isNotEmpty) ||
        _isFiltering) {
      _getManga = ref.watch(
        searchProvider(
          source: source,
          query: _query,
          page: 1,
          filterList: filters,
        ),
      );
    } else if (_selectedIndex == 1 && _query.isEmpty) {
      _getManga = ref.watch(getLatestUpdatesProvider(source: source, page: 1));
    } else if (_selectedIndex == 0 && _query.isEmpty) {
      _getManga = ref.watch(getPopularProvider(source: source, page: 1));
    }
    return Scaffold(
      appBar: AppBar(
        title: _isSearch
            ? null
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    !isLocal
                        ? "${source.name}"
                        : "${context.l10n.local_source} ${source.itemType.localized(context.l10n)}",
                  ),
                  source.notes != null && source.notes!.isNotEmpty
                      ? SizedBox(
                          height: 20,
                          child: Marquee(
                            text: l10n.extension_notes(source.notes!),
                            style: context.shiori.text.meta,
                            blankSpace: 40.0,
                            velocity: 30.0,
                            pauseAfterRound: const Duration(seconds: 1),
                            startPadding: 10.0,
                          ),
                        )
                      : Container(),
                ],
              ),
        leading: !_isSearch ? null : Container(),
        actions: [
          _isSearch
              ? SeachFormTextField(
                  onFieldSubmitted: (submit) {
                    _mangaList.clear();
                    setState(() {
                      if (submit.isNotEmpty) {
                        _selectedIndex = 2;

                        _query = submit;
                      } else {
                        _selectedIndex = 0;
                      }
                      _page = 1;
                    });
                    // Hand focus to the next button in the row so it never
                    // reverts to Popular / Latest.
                    if (isTv) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _postSearchFocus.requestFocus();
                      });
                    }
                  },
                  onChanged: (value) {},
                  onSuffixPressed: () {
                    _textEditingController.clear();
                    _mangaList.clear();
                    _query = "";
                    setState(() {});
                  },
                  onPressed: () {
                    setState(() {
                      if (_textEditingController.text.isEmpty) {
                        _leaveSearch();
                      } else {
                        Navigator.pop(context);
                      }
                    });
                  },
                  controller: _textEditingController,
                  focusNode: _searchFieldFocus,
                )
              : IconButton(
                  tooltip: MaterialLocalizations.of(context).searchFieldLabel,
                  splashRadius: 20,
                  onPressed: () {
                    setState(() {
                      _isSearch = true;
                    });
                    // Force focus onto the field so it doesn't revert to the
                    // previously focused pill while the search button unmounts.
                    if (isTv) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _searchFieldFocus.requestFocus();
                      });
                    }
                  },
                  icon: Icon(
                    Symbols.search_rounded,
                    fill: 1,
                    color: context.shiori.color.fgMuted,
                  ),
                ),
          // The local source has no site to refresh from: its list changes
          // when the folders are read again.
          if (isLocal)
            IconButton(
              tooltip: l10n.rescan_local_folder,
              splashRadius: 20,
              onPressed: _rescanLocalFolders,
              icon: const Icon(Symbols.folder_managed_rounded),
            ),
          if (isTv)
            IconButton(
              tooltip: context.l10n.change_display_mode,
              focusNode: _postSearchFocus,
              icon: Icon(displayTypeIcon),
              onPressed: () async {
                const order = [
                  DisplayType.comfortableGrid,
                  DisplayType.compactGrid,
                  DisplayType.list,
                ];
                final current = ref.read(mangaHomeDisplayTypeStateProvider);
                final picked = await showTvMenu(
                  context,
                  title: context.l10n.display_mode,
                  options: [
                    TvMenuOption(
                      context.l10n.comfortable_grid,
                      selected: current == DisplayType.comfortableGrid,
                    ),
                    TvMenuOption(
                      context.l10n.compact_grid,
                      selected: current == DisplayType.compactGrid,
                    ),
                    TvMenuOption(
                      context.l10n.list,
                      selected: current == DisplayType.list,
                    ),
                  ],
                );
                if (picked != null) {
                  ref
                      .read(mangaHomeDisplayTypeStateProvider.notifier)
                      .setMangaHomeDisplayType(order[picked]);
                }
              },
            )
          else
            ShioriMenuButton(
              icon: displayTypeIcon,
              tooltip: l10n.display_mode,
              items: [
                for (final (type, label) in [
                  (DisplayType.comfortableGrid, l10n.comfortable_grid),
                  (DisplayType.compactGrid, l10n.compact_grid),
                  (DisplayType.list, l10n.list),
                ])
                  ShioriMenuItem(
                    label: label,
                    checked: displayType == type,
                    onSelected: () => ref
                        .read(mangaHomeDisplayTypeStateProvider.notifier)
                        .setMangaHomeDisplayType(type),
                  ),
                null,
                ShioriMenuItem(
                  label: l10n.save_search,
                  icon: Symbols.bookmark_add_rounded,
                  onSelected: _promptSaveSearch,
                ),
                ShioriMenuItem(
                  label: l10n.saved_searches,
                  icon: Symbols.bookmarks_rounded,
                  onSelected: _showSavedSearches,
                ),
              ],
            ),
          if (!isLocal)
            if (isTv)
              IconButton(
                tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                icon: const Icon(Symbols.more_vert_rounded, fill: 1),
                onPressed: () async {
                  final picked = await showTvMenu(
                    context,
                    title: source.name ?? '',
                    options: [
                      TvMenuOption(context.l10n.open_in_browser),
                      TvMenuOption(context.l10n.settings),
                    ],
                  );
                  if (picked != null && mounted) _onSourceOverflow(picked);
                },
              )
            else
              ShioriMenuButton(
                tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
                items: [
                  ShioriMenuItem(
                    label: l10n.open_in_browser,
                    icon: Symbols.public_rounded,
                    onSelected: () => _onSourceOverflow(0),
                  ),
                  ShioriMenuItem(
                    label: l10n.settings,
                    icon: Symbols.settings_rounded,
                    onSelected: () => _onSourceOverflow(1),
                  ),
                ],
              ),
        ],
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(AppBar().preferredSize.height * 0.8),
          child: Column(
            children: [
              SizedBox(
                width: context.width(1),
                height: 45,
                child: SuperListView.builder(
                  scrollDirection: Axis.horizontal,
                  shrinkWrap: true,
                  itemCount: 3,
                  itemBuilder: (context, index) {
                    if (filterList.isEmpty && index == 2) {
                      return const SizedBox.shrink();
                    }
                    if (!supportsLatest && index == 1) {
                      return const SizedBox.shrink();
                    }
                    return MangasCardSelector(
                      icon: _types(context)[index].icon,
                      selected: _selectedIndex == index,
                      text: _types(context)[index].title,
                      onPressed: () async {
                        if (filters.isEmpty) {
                          filters = filterList;
                        }
                        if (index == 2) {
                          final result = await showShioriSheet<String>(
                            context,
                            title: l10n.filter,
                            builder: (context) => StatefulBuilder(
                              builder: (context, setState) {
                                return FilterSheetBody(
                                  filters: filters,
                                  onChanged: (values) =>
                                      setState(() => filters = values),
                                  onReset: () => setState(
                                    () =>
                                        filters = getFilterList(source: source),
                                  ),
                                  onApply: () =>
                                      Navigator.pop(context, 'filter'),
                                  resetLabel: l10n.reset,
                                  applyLabel: l10n.filter,
                                );
                              },
                            ),
                          );
                          if (result == 'filter') {
                            _mangaList.clear();
                            if (mounted) {
                              setState(() {
                                _selectedIndex = 2;
                                _isFiltering = true;
                                _page = 1;
                                _isLoading = false;
                              });
                            }

                            _getManga = ref.refresh(
                              searchProvider(
                                source: source,
                                query: _query,
                                page: 1,
                                filterList: filters,
                              ),
                            );
                          }
                        } else {
                          _mangaList.clear();
                          setState(() {
                            _selectedIndex = index;
                            _isFiltering = false;
                            _isSearch = false;
                            _query = "";
                            _textEditingController.clear();
                            _page = 1;
                            _isLoading = false;
                          });
                        }
                      },
                    );
                  },
                ),
              ),
              Container(
                color: context.shiori.color.accentInk,
                height: 0.3,
                width: context.width(1),
              ),
            ],
          ),
        ),
      ),
      // In developer mode, what failed in the source's code, on the page.
      body: Column(
        children: [
          SourceCodeErrorBanner(source: source, onCodeEdited: _reloadSource),
          Expanded(
            child: _getManga!.isLoading
                // Fetching a source page is the app's longest routine wait. Lay out
                // the grid the covers will land in rather than a centred spinner;
                // the list mode has no fixed cell shape to stand in for, so it keeps
                // the spinner.
                ? (displayType == DisplayType.list
                      ? const ProgressCenter()
                      : Consumer(
                          builder: (context, ref, child) => CoverGridSkeleton(
                            gridSize: ref.watch(
                              libraryGridSizeStateProvider(
                                itemType: source.itemType,
                              ),
                            ),
                            childAspectRatio:
                                displayType == DisplayType.comfortableGrid
                                ? 0.642
                                : 0.69,
                          ),
                        ))
                : _getManga!.when(
                    data: (data) {
                      if (_hasNextPage && !data!.hasNextPage) {
                        _hasNextPage = false;
                      }
                      if (_mangaList.isEmpty && data!.list.isNotEmpty) {
                        _mangaList.addAll(_named(data.list));
                      }
                      Widget buildProgressIndicator() {
                        return !(data!.list.isNotEmpty &&
                                (data.hasNextPage || _hasNextPage))
                            ? Container()
                            : _isLoading
                            ? const Center(
                                child: SizedBox(
                                  height: 100,
                                  width: 200,
                                  child: Center(child: ShioriLoading.inline()),
                                ),
                              )
                            : Padding(
                                padding: const EdgeInsets.all(ShioriSpace.s16),
                                child: Center(
                                  child: ShioriButton.secondary(
                                    label: l10n.load_more,
                                    icon: Symbols.expand_more_rounded,
                                    onPressed: () {
                                      if (!_getManga!.isLoading && mounted) {
                                        _loadNextPage();
                                      }
                                    },
                                  ),
                                ),
                              );
                      }

                      if (data!.list.isEmpty) {
                        return ShioriEmptyState(
                          icon: Symbols.search_off_rounded,
                          title: l10n.no_result,
                          compact: true,
                        );
                      }
                      _length = source.isFullData!
                          ? _fullDataLength
                          : _mangaList.length;
                      _length = (_mangaList.length < _length
                          ? _mangaList.length
                          : _length);
                      final isComfortableGrid =
                          displayType == DisplayType.comfortableGrid;
                      return Padding(
                        padding: const EdgeInsets.only(top: ShioriSpace.s12),
                        child: Column(
                          children: [
                            Flexible(
                              child: displayType == DisplayType.list
                                  ? SuperListViewWidget(
                                      controller: _scrollController,
                                      itemCount: _length + 1,
                                      itemBuilder: (context, index) {
                                        if (index == _length) {
                                          return buildProgressIndicator();
                                        }
                                        return MangaHomeImageCardListTile(
                                          itemType: source.itemType,
                                          manga: _mangaList[index],
                                          source: source,
                                          libraryManga:
                                              _libraryIndex[_mangaList[index]
                                                  .name],
                                        );
                                      },
                                    )
                                  : Consumer(
                                      builder: (context, ref, child) {
                                        final gridSize = ref.watch(
                                          libraryGridSizeStateProvider(
                                            itemType: source.itemType,
                                          ),
                                        );

                                        return GridViewWidget(
                                          gridSize: gridSize,
                                          controller: _scrollController,
                                          itemCount: _length + 1,
                                          childAspectRatio: isComfortableGrid
                                              ? 0.642
                                              : 0.69,
                                          itemBuilder: (context, index) {
                                            if (index == _length) {
                                              return buildProgressIndicator();
                                            }
                                            return MangaHomeImageCard(
                                              autofocus:
                                                  isTv &&
                                                  index == 0 &&
                                                  !_isSearch,
                                              itemType: source.itemType,
                                              manga: _mangaList[index],
                                              source: source,
                                              isComfortableGrid:
                                                  isComfortableGrid,
                                              libraryManga:
                                                  _libraryIndex[_mangaList[index]
                                                      .name],
                                            );
                                          },
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      );
                    },
                    // Retry with the provider this view reads, or open the
                    // source in the browser, the way past a Cloudflare check.
                    error: (error, stackTrace) {
                      // The stack too in developer mode, to see where it broke.
                      final detail = ref.watch(developerModeStateProvider)
                          ? '$error\n\n$stackTrace'
                          : error.toString();
                      Widget errorState({required bool serverDown}) =>
                          ErrorState(
                            detail: detail,
                            onRetry: _retry,
                            secondaryLabel: serverDown
                                ? l10n.start_server
                                : l10n.webview,
                            secondaryIcon: serverDown
                                ? Symbols.play_arrow_rounded
                                : Symbols.public_rounded,
                            onSecondary: serverDown
                                ? _startServerAndRetry
                                : _openSourceInWebView,
                          );
                      // A Mihon source cannot load without the extension
                      // server, so when that is what is down, starting it
                      // is the way out, not the browser.
                      if (isDesktop &&
                          source.sourceCodeLanguage ==
                              SourceCodeLanguage.mihon) {
                        return ExtensionServerDownBuilder(
                          builder: (context, serverDown) =>
                              errorState(serverDown: serverDown),
                        );
                      }
                      return errorState(serverDown: false);
                    },
                    loading: () => const ShioriLoading(),
                  ),
          ),
        ],
      ),
    );
  }
}
