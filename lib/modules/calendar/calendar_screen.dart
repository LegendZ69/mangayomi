import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/modules/calendar/models/upcoming_ui_model.dart';
import 'package:mangayomi/modules/calendar/providers/calendar_provider.dart';
import 'package:mangayomi/modules/calendar/widgets/upcoming_calendar.dart';
import 'package:mangayomi/modules/calendar/widgets/upcoming_item.dart'
    as widgets;
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/modules/widgets/progress_center.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/utils/date.dart';
import 'package:mangayomi/utils/fetch_interval.dart';
import 'package:mangayomi/utils/item_type_filters.dart';
import 'package:mangayomi/utils/item_type_localization.dart';
import 'package:mangayomi/modules/main_view/providers/tv_mode_provider.dart';

class CalendarScreen extends ConsumerStatefulWidget {
  final ItemType? itemType;
  const CalendarScreen({super.key, this.itemType});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  late ItemType? itemType;
  late List<ItemType> _visibleTypes;

  /// Currently displayed year/month on the calendar.
  late DateTime _selectedYearMonth;

  /// Header GlobalKeys so clicking a calendar day scrolls to that date.
  final Map<DateTime, GlobalKey> _headerKeys = {};

  final _scrollController = ScrollController();

  /// The list [_upcoming] was computed from. It reads every series' latest
  /// chapter, so it is computed again only for a new list from the stream,
  /// not on each rebuild (a month paged, a day tapped).
  List<Manga>? _upcomingSource;
  _UpcomingData? _upcoming;

  @override
  void initState() {
    super.initState();
    // Anime-only TV layout shows just anime. Force it rather than intersecting
    // with hiddenItemTypes, which can be empty if the Anime library is hidden.
    _visibleTypes = ref.read(animeOnlyTvModeProvider)
        ? const [ItemType.anime]
        : hiddenItemTypes(ref.read(hideItemsStateProvider));
    final initialItemType = widget.itemType ?? ItemType.manga;
    if (_visibleTypes.contains(initialItemType)) {
      itemType = initialItemType;
    } else {
      itemType = _visibleTypes.isNotEmpty ? _visibleTypes.first : null;
    }
    final now = DateTime.now();
    _selectedYearMonth = DateTime(now.year, now.month);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final data = ref.watch(getCalendarStreamProvider(itemType: itemType));

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.calendar),
        actions: [
          IconButton(
            icon: const Icon(Symbols.help_rounded),
            tooltip: l10n.calendar_info,
            onPressed: () {
              showDialog(
                context: context,
                builder: (ctx) => ShioriDialog(
                  title: l10n.calendar,
                  content: Text(l10n.calendar_info),
                  actions: [
                    ShioriButton(
                      label: MaterialLocalizations.of(ctx).okButtonLabel,
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: data.when(
        data: (mangaList) {
          if (!identical(mangaList, _upcomingSource)) {
            _upcomingSource = mangaList;
            _upcoming = _buildUpcomingData(mangaList);
            // A date keeps its key, so its header is not remounted.
            final keys = {
              for (final date in _upcoming!.headerIndexes.keys)
                date: _headerKeys[date] ?? GlobalKey(),
            };
            _headerKeys
              ..clear()
              ..addAll(keys);
          }
          final upcomingData = _upcoming!;

          return _buildContent(upcomingData.items, upcomingData.events);
        },
        error: (error, stackTrace) => ErrorState(
          message: l10n.calendar_no_data,
          detail: error.toString(),
        ),
        loading: () => const ProgressCenter(),
      ),
    );
  }

  Widget _buildContent(List<UpcomingUIModel> items, Map<DateTime, int> events) {
    final l10n = context.l10n;

    return CustomScrollView(
      controller: _scrollController,
      slivers: [
        // Item type selector
        if (_visibleTypes.length > 1)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ShioriSpace.s16,
                vertical: ShioriSpace.s8,
              ),
              // The same switcher as the library's media.
              child: ShioriSegmentedControl<ItemType>(
                segments: [
                  for (final type in _visibleTypes)
                    ShioriSegment(value: type, label: type.localized(l10n)),
                ],
                selected: itemType ?? _visibleTypes.first,
                onSelected: (type) => setState(() => itemType = type),
              ),
            ),
          ),

        SliverToBoxAdapter(
          child: UpcomingCalendar(
            selectedYearMonth: _selectedYearMonth,
            events: events,
            setSelectedYearMonth: (yearMonth) {
              setState(() {
                _selectedYearMonth = yearMonth;
              });
            },
            onClickDay: (date) => unawaited(_scrollToDate(date)),
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: ShioriSpace.s8)),

        // All upcoming items (date headers + manga tiles)
        if (items.isEmpty)
          SliverToBoxAdapter(
            child: ShioriEmptyState(
              icon: Symbols.event_busy_rounded,
              title: l10n.calendar_no_data,
              compact: true,
            ),
          )
        else
          SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              final item = items[index];
              return switch (item) {
                UpcomingHeader(:final date, :final mangaCount) => _DateHeading(
                  key: _headerKeys[date],
                  date: date,
                  mangaCount: mangaCount,
                ),
                UpcomingItem(:final manga) => widgets.UpcomingItem(
                  manga: manga,
                  onTap: () =>
                      context.push('/manga-reader/detail', extra: manga.id),
                ),
              };
            }, childCount: items.length),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: ShioriSpace.s16)),
      ],
    );
  }

  /// Scrolls to the header for [date]. The list is built lazily, so a header
  /// a few screens away has no context yet: the list is moved towards it a
  /// screen at a time until it is built, then brought into view.
  Future<void> _scrollToDate(DateTime date) async {
    for (var step = 0; step < 200 && mounted; step++) {
      // Read again each step: a new list from the stream may have come in.
      final upcoming = _upcoming;
      final target = upcoming?.headerIndexes[date];
      if (upcoming == null || target == null) return;
      final headerContext = _headerKeys[date]?.currentContext;
      if (headerContext != null && headerContext.mounted) {
        await Scrollable.ensureVisible(
          headerContext,
          duration: ShioriMotion.enter,
          curve: Curves.easeInOut,
        );
        return;
      }
      if (!_scrollController.hasClients) return;
      final position = _scrollController.position;
      // Headers are built in a run; one built before the target means it is
      // further down. With none built, its share of the list says where.
      final built = [
        for (final MapEntry(key: day, value: index)
            in upcoming.headerIndexes.entries)
          if (_headerKeys[day]?.currentContext != null) index,
      ];
      final down = built.isNotEmpty
          ? built.first < target
          : target / upcoming.items.length * position.maxScrollExtent >
                position.pixels;
      final next =
          (position.pixels +
                  (down
                      ? position.viewportDimension
                      : -position.viewportDimension))
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (next == position.pixels) return;
      position.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// Builds the upcoming UI model list, events map, and header indexes
  /// from the raw manga list.
  _UpcomingData _buildUpcomingData(List<Manga> mangaList) {
    // 1. Compute expected next update date for each manga
    final List<({Manga manga, DateTime expectedDate})> mangaWithDates = [];
    for (final manga in mangaList) {
      final expectedDate = _computeExpectedDate(manga);
      if (expectedDate != null) {
        mangaWithDates.add((manga: manga, expectedDate: expectedDate));
      }
    }

    // 2. Sort by date ascending
    mangaWithDates.sort((a, b) => a.expectedDate.compareTo(b.expectedDate));

    // 3. Group by date and build UI models with headers
    final List<UpcomingUIModel> items = [];
    final Map<DateTime, int> events = {};
    final Map<DateTime, int> headerIndexes = {};

    DateTime? lastDate;
    int countForGroup = 0;
    int headerIndex = -1;

    for (final entry in mangaWithDates) {
      final date = DateTime(
        entry.expectedDate.year,
        entry.expectedDate.month,
        entry.expectedDate.day,
      );

      if (lastDate == null || date != lastDate) {
        // Finalize count for previous group
        if (headerIndex >= 0) {
          final prevHeader = items[headerIndex] as UpcomingHeader;
          items[headerIndex] = UpcomingHeader(
            date: prevHeader.date,
            mangaCount: countForGroup,
          );
          events[prevHeader.date] = countForGroup;
        }

        // Start new group
        headerIndex = items.length;
        headerIndexes[date] = headerIndex;
        items.add(UpcomingHeader(date: date, mangaCount: 0));
        countForGroup = 0;
        lastDate = date;
      }

      items.add(UpcomingItem(manga: entry.manga, expectedDate: date));
      countForGroup++;
    }

    // Finalize last group
    if (headerIndex >= 0 && headerIndex < items.length) {
      final lastHeader = items[headerIndex] as UpcomingHeader;
      items[headerIndex] = UpcomingHeader(
        date: lastHeader.date,
        mangaCount: countForGroup,
      );
      events[lastHeader.date] = countForGroup;
    }

    return _UpcomingData(
      items: items,
      events: events,
      headerIndexes: headerIndexes,
    );
  }

  /// Computes the expected next update date for a mang
  DateTime? _computeExpectedDate(Manga manga) {
    if (manga.smartUpdateDays == null || manga.smartUpdateDays! <= 0) {
      return null;
    }
    final lastChapter = chapterRepository.findLatestByMangaId(manga.id);
    final lastChapterMs = int.tryParse(lastChapter?.dateUpload ?? '');
    return FetchInterval.computeExpectedDate(
      lastChapterDateMs: lastChapterMs,
      lastUpdateMs: manga.lastUpdate,
      interval: manga.smartUpdateDays,
    );
  }
}

/// Internal data class for computed upcoming state.
class _UpcomingData {
  final List<UpcomingUIModel> items;
  final Map<DateTime, int> events;
  final Map<DateTime, int> headerIndexes;

  const _UpcomingData({
    required this.items,
    required this.events,
    required this.headerIndexes,
  });
}

/// Date heading with relative date text + count badge.
class _DateHeading extends ConsumerWidget {
  final DateTime date;
  final int mangaCount;

  const _DateHeading({super.key, required this.date, required this.mangaCount});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A day's group as the history and the updates title theirs.
    return ShioriSectionHeader(
      overline: true,
      title: dateFormat(
        date.millisecondsSinceEpoch.toString(),
        context: context,
        ref: ref,
        useRelativeTimesTamps: true,
        showInDaysFuture: true,
      ),
      count: mangaCount,
    );
  }
}
