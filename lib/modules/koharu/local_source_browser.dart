import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/utils/library_membership.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/modules/manga/home/providers/state_provider.dart';
import 'package:mangayomi/modules/widgets/bottom_text_widget.dart';
import 'package:mangayomi/modules/widgets/cover_view_widget.dart';
import 'package:mangayomi/modules/widgets/entry_badge_chip.dart';
import 'package:mangayomi/modules/widgets/gridview_widget.dart';
import 'package:mangayomi/modules/widgets/in_library_badge.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

enum LocalSourceFilter {
  all,
  inLibrary,
  notInLibrary,
  localFiles,
  koharu,
  translated,
  unread,
}

enum LocalSourceSort { name, recent, itemCount, translationProgress, unread }

class _UnifiedLocalEntry {
  const _UnifiedLocalEntry({
    required this.key,
    required this.title,
    this.localManga,
    this.koharuProject,
    this.linkedOnlineManga,
    required this.chapterCount,
    required this.unreadCount,
    required this.recentMs,
  });

  final String key;
  final String title;
  final Manga? localManga;
  final KoharuProjectInfo? koharuProject;
  final Manga? linkedOnlineManga;
  final int chapterCount;
  final int unreadCount;
  final int recentMs;

  bool get inLibrary => localManga?.favorite ?? false;
  bool get hasLocalFiles => localManga != null;
  bool get hasKoharu => koharuProject != null;
  double get translationProgress => koharuProject?.translationProgress ?? -1;
  int get countForSort =>
      localManga != null ? chapterCount : (koharuProject?.pageCount ?? 0);
}

/// Unified Local Source browser with live search, filter chips, sort controls,
/// grid/list display modes, Better Koharu `.khr` project integration, and
/// bi-directional deletion.
class LocalSourceBrowserBody extends ConsumerStatefulWidget {
  const LocalSourceBrowserBody({
    super.key,
    required this.itemType,
    this.initialQuery = '',
    this.initialLatest = false,
  });

  final ItemType itemType;
  final String initialQuery;
  final bool initialLatest;

  @override
  ConsumerState<LocalSourceBrowserBody> createState() =>
      _LocalSourceBrowserBodyState();
}

class _LocalSourceBrowserBodyState
    extends ConsumerState<LocalSourceBrowserBody> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  StreamSubscription<List<Manga>>? _localSub;
  List<Manga> _localMangas = const [];
  LocalSourceFilter _filter = LocalSourceFilter.all;
  late LocalSourceSort _sort = widget.initialLatest
      ? LocalSourceSort.recent
      : LocalSourceSort.name;
  late bool _descending = widget.initialLatest;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery.trim();
    if (initial.isNotEmpty) {
      _searchController.text = initial;
    }
    _localSub = mangaRepository
        .watchLocalByItemType(widget.itemType)
        .listen((mangas) {
          if (!mounted) return;
          setState(() {
            _localMangas = mangas
                .where(isMangayomiLocalEntry)
                .toList(growable: false);
          });
        });
  }

  @override
  void didUpdateWidget(covariant LocalSourceBrowserBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.initialQuery.trim();
    if (next != oldWidget.initialQuery.trim() && next.isNotEmpty) {
      _searchController.text = next;
      _filter = LocalSourceFilter.all;
    }
  }

  @override
  void dispose() {
    _localSub?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    final c = tokens.color;
    final displayType = ref.watch(mangaHomeDisplayTypeStateProvider);
    final koharuSettings =
        ref.watch(koharuSettingsProvider).asData?.value ??
        const KoharuSettings();
    final showKoharu =
        isDesktop &&
        widget.itemType == ItemType.manga &&
        koharuSettings.enabled;
    final koharuProjects = showKoharu
        ? (ref.watch(koharuProjectsProvider).asData?.value ?? const [])
        : const <KoharuProjectInfo>[];

    final entries = _buildEntries(
      localMangas: _localMangas,
      koharuProjects: koharuProjects,
      settings: koharuSettings,
    );
    final filtered = _applySearchFilterSort(entries);

    return Column(
      children: [
        // Live search + sort controls
        Padding(
          padding: const EdgeInsets.fromLTRB(
            ShioriSpace.s16,
            ShioriSpace.s12,
            ShioriSpace.s16,
            ShioriSpace.s8,
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Symbols.search_rounded),
                    hintText: 'Search ${entries.length} local items...',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Symbols.close_rounded),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: ShioriSpace.s8),
              ShioriMenuButton(
                icon: Symbols.sort_rounded,
                tooltip: 'Sort: ${_sortLabel(_sort)}',
                items: [
                  for (final option in [
                    LocalSourceSort.name,
                    LocalSourceSort.recent,
                    LocalSourceSort.itemCount,
                    if (showKoharu) LocalSourceSort.translationProgress,
                    LocalSourceSort.unread,
                  ])
                    ShioriMenuItem(
                      label: _sortLabel(option),
                      checked: _sort == option,
                      onSelected: () {
                        setState(() {
                          if (_sort == option) {
                            _descending = !_descending;
                          } else {
                            _sort = option;
                            _descending = option != LocalSourceSort.name;
                          }
                        });
                      },
                    ),
                ],
              ),
              IconButton(
                tooltip: _descending ? 'Descending' : 'Ascending',
                icon: Icon(
                  _descending
                      ? Symbols.arrow_downward_rounded
                      : Symbols.arrow_upward_rounded,
                ),
                onPressed: () => setState(() => _descending = !_descending),
              ),
            ],
          ),
        ),
        // Filter chips
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: ShioriSpace.s16),
            children: [
              for (final chip in <(LocalSourceFilter, String)>[
                (LocalSourceFilter.all, 'All · ${entries.length}'),
                (
                  LocalSourceFilter.inLibrary,
                  'In Library · ${entries.where((e) => e.inLibrary).length}',
                ),
                (
                  LocalSourceFilter.notInLibrary,
                  'Not in Library · ${entries.where((e) => !e.inLibrary).length}',
                ),
                (
                  LocalSourceFilter.localFiles,
                  'Local Files · ${entries.where((e) => e.hasLocalFiles).length}',
                ),
                if (showKoharu) ...[
                  (
                    LocalSourceFilter.koharu,
                    'Koharu · ${entries.where((e) => e.hasKoharu).length}',
                  ),
                  (
                    LocalSourceFilter.translated,
                    'Translated · ${entries.where((e) => e.koharuProject?.hasAnyTranslation == true).length}',
                  ),
                ],
                (
                  LocalSourceFilter.unread,
                  'Unread · ${entries.where((e) => e.unreadCount > 0).length}',
                ),
              ])
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    end: ShioriSpace.s8,
                  ),
                  child: ChoiceChip(
                    label: Text(chip.$2),
                    selected: _filter == chip.$1,
                    onSelected: (_) => setState(() => _filter = chip.$1),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: ShioriSpace.s4),
        Container(color: c.hairline, height: 0.5),
        Expanded(
          child: filtered.isEmpty
              ? ShioriEmptyState(
                  icon: Symbols.folder_off_rounded,
                  title: entries.isEmpty
                      ? 'No local items found'
                      : 'No items match the current search/filter',
                  compact: true,
                )
              : displayType == DisplayType.list
              ? ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(vertical: ShioriSpace.s8),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) => _buildListTile(
                    context,
                    filtered[index],
                    koharuSettings,
                  ),
                )
              : _buildGrid(context, filtered, displayType, koharuSettings),
        ),
      ],
    );
  }

  List<_UnifiedLocalEntry> _buildEntries({
    required List<Manga> localMangas,
    required List<KoharuProjectInfo> koharuProjects,
    required KoharuSettings settings,
  }) {
    final matcher = ref.read(koharuMatcherProvider);
    final allMangas = _safeLoadAllMangas();
    final onlineMangas = allMangas
        .where(
          (m) =>
              m.itemType == widget.itemType &&
              !isMangayomiLocalEntry(m) &&
              m.source != 'koharu',
        )
        .toList();

    final usedKoharuPaths = <String>{};
    final out = <_UnifiedLocalEntry>[];

    // Deduplicate local entries by id.
    final seenLocalIds = <int>{};
    for (final manga in localMangas) {
      if (manga.id != null && !seenLocalIds.add(manga.id!)) continue;
      final chapters = manga.id != null
          ? chapterRepository.getAllByMangaId(manga.id)
          : manga.chapters.toList();
      final unread = chapters.where((ch) => !(ch.isRead ?? false)).length;

      final matchedKoharu = koharuProjects.isNotEmpty
          ? matcher.matchProjectForManga(manga, koharuProjects, settings)
          : null;
      if (matchedKoharu != null) {
        usedKoharuPaths.add(matchedKoharu.path);
      }

      Manga? linkedOnline;
      for (final online in onlineMangas) {
        if (matchLocalMangasForManga(
          online,
          [manga],
          settings,
          matcher,
        ).isNotEmpty) {
          linkedOnline = online;
          break;
        }
      }

      final recentMs = [
        manga.dateAdded ?? 0,
        manga.updatedAt ?? 0,
        manga.lastUpdate ?? 0,
        matchedKoharu?.lastModifiedMs ?? 0,
      ].reduce((a, b) => a > b ? a : b);

      out.add(
        _UnifiedLocalEntry(
          key: 'local:${manga.id ?? manga.link ?? manga.name}',
          title: (manga.name ?? '').trim().isNotEmpty
              ? manga.name!.trim()
              : (matchedKoharu?.name ?? 'Untitled'),
          localManga: manga,
          koharuProject: matchedKoharu,
          linkedOnlineManga: linkedOnline,
          chapterCount: chapters.length,
          unreadCount: unread,
          recentMs: recentMs,
        ),
      );
    }

    // Add standalone Koharu `.khr` projects not paired with an existing local entry.
    for (final proj in koharuProjects) {
      if (usedKoharuPaths.contains(proj.path)) continue;
      final matchedOnlines = matcher.matchMangasForProject(
        proj,
        onlineMangas,
        settings,
      );
      out.add(
        _UnifiedLocalEntry(
          key: 'koharu:${proj.path}',
          title: proj.name,
          koharuProject: proj,
          linkedOnlineManga: matchedOnlines.firstOrNull,
          chapterCount: proj.pageCount,
          unreadCount: 1,
          recentMs: proj.lastModifiedMs,
        ),
      );
    }

    return out;
  }

  List<_UnifiedLocalEntry> _applySearchFilterSort(
    List<_UnifiedLocalEntry> entries,
  ) {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = entries.where((entry) {
      if (query.isNotEmpty) {
        final inTitle = entry.title.toLowerCase().contains(query);
        final inKoharu =
            entry.koharuProject?.name.toLowerCase().contains(query) ?? false;
        final inOnline =
            entry.linkedOnlineManga?.name?.toLowerCase().contains(query) ??
            false;
        if (!inTitle && !inKoharu && !inOnline) return false;
      }
      return switch (_filter) {
        LocalSourceFilter.all => true,
        LocalSourceFilter.inLibrary => entry.inLibrary,
        LocalSourceFilter.notInLibrary => !entry.inLibrary,
        LocalSourceFilter.localFiles => entry.hasLocalFiles,
        LocalSourceFilter.koharu => entry.hasKoharu,
        LocalSourceFilter.translated =>
          entry.koharuProject?.hasAnyTranslation == true,
        LocalSourceFilter.unread => entry.unreadCount > 0,
      };
    }).toList();

    int compare(_UnifiedLocalEntry a, _UnifiedLocalEntry b) {
      final base = switch (_sort) {
        LocalSourceSort.name => a.title.toLowerCase().compareTo(
          b.title.toLowerCase(),
        ),
        LocalSourceSort.recent => a.recentMs.compareTo(b.recentMs),
        LocalSourceSort.itemCount => a.countForSort.compareTo(b.countForSort),
        LocalSourceSort.translationProgress => a.translationProgress.compareTo(
          b.translationProgress,
        ),
        LocalSourceSort.unread => a.unreadCount.compareTo(b.unreadCount),
      };
      if (base != 0) return _descending ? -base : base;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    }

    filtered.sort(compare);
    return filtered;
  }

  Widget _buildGrid(
    BuildContext context,
    List<_UnifiedLocalEntry> entries,
    DisplayType displayType,
    KoharuSettings settings,
  ) {
    final gridSize = ref.watch(
      libraryGridSizeStateProvider(itemType: widget.itemType),
    );
    final isComfortable = displayType == DisplayType.comfortableGrid;
    return Padding(
      padding: const EdgeInsets.only(top: ShioriSpace.s8),
      child: GridViewWidget(
        gridSize: gridSize,
        controller: _scrollController,
        itemCount: entries.length,
        childAspectRatio: isComfortable ? 0.642 : 0.69,
        itemBuilder: (context, index) => _buildGridCard(
          context,
          entries[index],
          isComfortable: isComfortable,
          settings: settings,
        ),
      ),
    );
  }

  Widget _buildGridCard(
    BuildContext context,
    _UnifiedLocalEntry entry, {
    required bool isComfortable,
    required KoharuSettings settings,
  }) {
    final c = context.shiori.color;
    final imageProvider = _coverImageFor(entry);
    final koharu = entry.koharuProject;

    return CoverViewWidget(
      isComfortableGrid: isComfortable,
      bottomTextWidget: BottomTextWidget(
        maxLines: 1,
        text: entry.title,
        isComfortableGrid: isComfortable,
      ),
      image: imageProvider,
      onTap: () => _openEntry(entry),
      onLongPress: () => _showEntryActionsSheet(entry, settings),
      onSecondaryTap: () => _showEntryActionsSheet(entry, settings),
      children: [
        if (entry.inLibrary) Container(color: inLibraryVeil),
        if (entry.inLibrary)
          const PositionedDirectional(
            top: ShioriSpace.s4,
            start: ShioriSpace.s4,
            child: InLibraryBadge(),
          ),
        PositionedDirectional(
          top: ShioriSpace.s4,
          end: ShioriSpace.s4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (koharu != null)
                EntryBadgeChip(
                  label: koharu.shortBadgeLabel,
                  tone: koharu.lastRun?.isFailed == true
                      ? c.error
                      : koharu.isExported && !koharu.hasUnexportedChanges
                      ? c.completed
                      : koharu.hasAnyTranslation
                      ? EntryBadgeChip.accent(context)
                      : null,
                  strong: koharu.isOpenInKoharu,
                )
              else
                EntryBadgeChip(label: '${entry.chapterCount} ch'),
              if (entry.linkedOnlineManga != null) ...[
                const SizedBox(height: 3),
                EntryBadgeChip(
                  label: entry.linkedOnlineManga!.source ?? 'Online',
                  tone: c.offline,
                ),
              ],
            ],
          ),
        ),
        if (!isComfortable) BottomTextWidget(text: entry.title),
      ],
    );
  }

  Widget _buildListTile(
    BuildContext context,
    _UnifiedLocalEntry entry,
    KoharuSettings settings,
  ) {
    final tokens = context.shiori;
    final c = tokens.color;
    final imageProvider = _coverImageFor(entry);
    final koharu = entry.koharuProject;
    final subtitleParts = <String>[
      if (entry.localManga != null)
        '${entry.chapterCount} chapters (${entry.unreadCount} unread)',
      if (koharu != null)
        'Koharu: ${koharu.pageCount} pages • ${koharu.translationPercent}% translated',
      if (entry.linkedOnlineManga != null)
        'Linked: ${entry.linkedOnlineManga!.source ?? "Online"}',
    ];

    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: 44,
          height: 62,
          child: imageProvider != null
              ? Image(
                  image: imageProvider,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    color: c.ink2,
                    child: const Icon(Symbols.folder_rounded, size: 20),
                  ),
                )
              : Container(
                  color: c.ink2,
                  child: Icon(
                    koharu != null
                        ? Symbols.translate_rounded
                        : Symbols.folder_rounded,
                    size: 20,
                  ),
                ),
        ),
      ),
      title: Text(
        entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: tokens.text.row.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        subtitleParts.join(' • '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: tokens.text.meta.copyWith(color: c.fgMuted),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry.inLibrary)
            const Padding(
              padding: EdgeInsetsDirectional.only(end: ShioriSpace.s4),
              child: InLibraryBadge(),
            ),
          if (koharu != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: ShioriSpace.s4),
              child: EntryBadgeChip(
                label: koharu.shortBadgeLabel,
                tone: koharu.hasAnyTranslation
                    ? EntryBadgeChip.accent(context)
                    : null,
                strong: koharu.isOpenInKoharu,
              ),
            ),
          IconButton(
            tooltip: 'Actions',
            icon: const Icon(Symbols.more_vert_rounded),
            onPressed: () => _showEntryActionsSheet(entry, settings),
          ),
        ],
      ),
      onTap: () => _openEntry(entry),
      onLongPress: () => _showEntryActionsSheet(entry, settings),
    );
  }

  ImageProvider? _coverImageFor(_UnifiedLocalEntry entry) {
    final localCover = entry.localManga?.customCoverImage;
    if (localCover != null && localCover.isNotEmpty) {
      return MemoryImage(Uint8List.fromList(localCover));
    }
    final koharuCover = entry.koharuProject?.coverBlobPath;
    if (koharuCover != null && File(koharuCover).existsSync()) {
      return FileImage(File(koharuCover));
    }
    return null;
  }

  Future<void> _openEntry(_UnifiedLocalEntry entry) async {
    if (entry.localManga?.id != null) {
      await context.push('/manga-reader/detail', extra: entry.localManga!.id!);
      return;
    }
    if (entry.koharuProject != null) {
      await openKoharuInNativeReader(
        context: context,
        ref: ref,
        project: entry.koharuProject!,
        linkedManga: entry.linkedOnlineManga,
      );
    }
  }

  Future<void> _showEntryActionsSheet(
    _UnifiedLocalEntry entry,
    KoharuSettings settings,
  ) async {
    final bridge = ref.read(koharuBridgeServiceProvider);
    await showShioriSheet<void>(
      context,
      title: entry.title,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (entry.localManga?.id != null)
              ListTile(
                leading: const Icon(Symbols.menu_book_rounded),
                title: const Text('Open Local Source Details'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  context.push(
                    '/manga-reader/detail',
                    extra: entry.localManga!.id!,
                  );
                },
              ),
            if (entry.koharuProject != null) ...[
              ListTile(
                leading: const Icon(Symbols.translate_rounded),
                title: Text(
                  'Read Koharu Translation (${entry.koharuProject!.translationPercent}%)',
                ),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await openKoharuInNativeReader(
                    context: context,
                    ref: ref,
                    project: entry.koharuProject!,
                    linkedManga: entry.linkedOnlineManga ?? entry.localManga,
                  );
                },
              ),
              ListTile(
                leading: const Icon(Symbols.sync_rounded),
                title: const Text('Sync Koharu to Local Library'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await showSyncKoharuProjectDialog(
                    context: context,
                    ref: ref,
                    project: entry.koharuProject!,
                    linkedManga: entry.linkedOnlineManga ?? entry.localManga,
                  );
                },
              ),
            ],
            if (entry.linkedOnlineManga?.id != null)
              ListTile(
                leading: const Icon(Symbols.public_rounded),
                title: Text(
                  'Open Linked Online Entry (${entry.linkedOnlineManga!.source ?? "Online"})',
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  context.push(
                    '/manga-reader/detail',
                    extra: entry.linkedOnlineManga!.id!,
                  );
                },
              ),
            if (entry.localManga != null)
              ListTile(
                leading: Icon(
                  entry.inLibrary
                      ? Symbols.heart_minus_rounded
                      : Symbols.favorite_rounded,
                ),
                title: Text(
                  entry.inLibrary ? 'Remove from Library' : 'Add to Library',
                ),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await setInLibraryWithUndo(
                    entry.localManga!,
                    inLibrary: !entry.inLibrary,
                  );
                },
              ),
            ListTile(
              leading: const Icon(Symbols.folder_open_rounded),
              title: const Text('Reveal in Finder'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                if (entry.localManga != null) {
                  await revealLocalPath(await localPathOf(entry.localManga!));
                } else if (entry.koharuProject != null) {
                  await bridge.revealProject(entry.koharuProject!.path);
                }
              },
            ),
            ListTile(
              leading: Icon(
                Symbols.delete_rounded,
                color: sheetCtx.shiori.color.error.foreground,
              ),
              title: Text(
                entry.hasLocalFiles && entry.hasKoharu
                    ? 'Delete Local Source & Koharu Project'
                    : entry.hasKoharu
                    ? 'Delete Koharu Project'
                    : 'Delete Local Source',
                style: TextStyle(color: sheetCtx.shiori.color.error.foreground),
              ),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _confirmAndDeleteEntry(entry, settings);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmAndDeleteEntry(
    _UnifiedLocalEntry entry,
    KoharuSettings settings,
  ) async {
    final willDeleteBoth = entry.hasLocalFiles && entry.hasKoharu;
    final confirmed = await showShioriConfirm(
      context,
      title: 'Delete "${entry.title}"?',
      message: willDeleteBoth
          ? 'This will permanently delete the local source files in Mangayomi AND its matching Better Koharu project (.khr).'
          : entry.hasKoharu
          ? 'This will permanently delete the Better Koharu project "${entry.koharuProject!.name}.khr" and any matching local source files.'
          : 'This will permanently delete the local source files on disk and remove it from Mangayomi.',
      confirmLabel: 'Delete',
      cancelLabel: 'Cancel',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);

    if (entry.koharuProject != null) {
      final res = await deleteKoharuProjectAndLocalSource(
        ref: ref,
        project: entry.koharuProject!,
        settings: settings,
        alsoDeleteLocalSource: true,
      );
      if (res.koharuWasLocked) {
        botToast(
          res.error ?? 'Project is currently open in Better Koharu.',
          tone: ShioriToastTone.warning,
          second: 4,
        );
        return;
      }
      if (res.error != null) {
        botToast(res.error!, tone: ShioriToastTone.error, second: 4);
        return;
      }
    }

    if (entry.localManga != null) {
      final localManga = entry.localManga!;
      if (entry.koharuProject == null) {
        final koharuRes = await deleteMatchingKoharuProjectForLocalManga(
          container: container,
          manga: localManga,
        );
        if (koharuRes.koharuWasLocked) {
          botToast(
            koharuRes.error ??
                'Matched Koharu project is currently open in Better Koharu. Close it in Koharu before deleting.',
            tone: ShioriToastTone.warning,
            second: 4,
          );
          return;
        }
      }
      if (localManga.id == null ||
          mangaRepository.findById(localManga.id!) != null) {
        try {
          localManga.chapters.loadSync();
          final mangaDir = await deleteImport(localManga, '');
          await mangaRepository.removeFromLibrary(localManga);
          if (mangaDir.isNotEmpty) {
            deleteDirectoryIfEmptyOrOsJunk(Directory(mangaDir));
          }
          await sweepImportedCopies();
        } catch (_) {}
      }
    }

    botToast(
      willDeleteBoth
          ? 'Deleted "${entry.title}" from Local Source and Better Koharu'
          : 'Deleted "${entry.title}"',
      tone: ShioriToastTone.success,
      second: 3,
    );
  }

  List<Manga> _safeLoadAllMangas() {
    try {
      return mangaRepository.getAll();
    } catch (_) {
      return const [];
    }
  }

  static String _sortLabel(LocalSourceSort sort) => switch (sort) {
    LocalSourceSort.name => 'Name',
    LocalSourceSort.recent => 'Recently Updated',
    LocalSourceSort.itemCount => 'Chapters / Pages',
    LocalSourceSort.translationProgress => 'Translation Progress',
    LocalSourceSort.unread => 'Unread',
  };
}
