import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_search.dart';
import 'package:mangayomi/modules/tracker_library/tracker_library_card.dart';
import 'package:mangayomi/modules/tracker_library/tracker_library_section.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:mangayomi/repositories/tracker_library_cache_repository.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

class TrackerSectionScreen extends StatefulWidget {
  final TrackLibrarySection section;

  const TrackerSectionScreen({super.key, required this.section});

  @override
  State<TrackerSectionScreen> createState() => _TrackerSectionScreenState();
}

class _TrackerSectionScreenState extends State<TrackerSectionScreen> {
  String _errorMessage = "";
  bool _isLoading = true;
  List<TrackSearch> _tracks = [];
  late StreamSubscription<List<Track>> _trackStreamSub;
  Map<int, Track> _trackIndex = {};

  @override
  void initState() {
    super.initState();
    _fetchData();
    _subscribeToTracks();
  }

  void _subscribeToTracks() {
    final itemType = widget.section.itemType;
    _trackStreamSub = trackRepository
        .watchByItemTypesWithMangaId(
          // The trackers keep light novels on their manga side, and a
          // novel's track is saved as a novel's.
          itemType == ItemType.anime
              ? const [ItemType.anime]
              : const [ItemType.manga, ItemType.novel],
        )
        .listen((tracks) {
          if (mounted) {
            setState(() {
              _trackIndex = {
                for (final t in tracks)
                  // Media ids are each tracker's own: the same number on
                  // another tracker is another series.
                  if (t.mediaId != null && t.syncId == widget.section.syncId)
                    t.mediaId!: t,
              };
            });
            // Read from the device: a change to an entry moves it between
            // shelves at once.
            if (!widget.section.cache) _fetchData();
          }
        });
  }

  @override
  void didUpdateWidget(covariant TrackerSectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Shelves of two trackers can share a name, and so this state: what it
    // holds is the other tracker's, whose media ids mean other series.
    if (oldWidget.section.itemType != widget.section.itemType ||
        oldWidget.section.syncId != widget.section.syncId) {
      _trackStreamSub.cancel();
      _trackIndex = {};
      _tracks = [];
      _isLoading = true;
      _subscribeToTracks();
    }
    _fetchData();
  }

  @override
  void dispose() {
    _trackStreamSub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    return Scaffold(
      body: IntrinsicHeight(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(dense: true, title: Text(widget.section.name)),
            _isLoading
                ? const SizedBox(
                    height: 60,
                    child: Center(child: ShioriSkeleton.line(width: 160)),
                  )
                : Builder(
                    builder: (context) {
                      if (_errorMessage.isNotEmpty) {
                        return ErrorState(
                          compact: true,
                          detail: _errorMessage,
                          onRetry: () {
                            setState(() {
                              _isLoading = true;
                              _errorMessage = "";
                            });
                            _fetchData();
                          },
                        );
                      }
                      if (_tracks.isNotEmpty) {
                        return SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final track in _tracks)
                                TrackerLibraryImageCard(
                                  track: track,
                                  itemType: widget.section.itemType,
                                  libraryTrack: _trackIndex[track.mediaId],
                                ),
                            ],
                          ),
                        );
                      }
                      return SizedBox(
                        height: 60,
                        child: ShioriEmptyState(
                          icon: Symbols.search_off_rounded,
                          title: l10n.no_result,
                          compact: true,
                        ),
                      );
                    },
                  ),
          ],
        ),
      ),
    );
  }

  /// Bumped by each fetch. Fetches overlap (another search, another tracker,
  /// a rebuild) and can answer in any order: only the latest one is shown.
  int _fetchGeneration = 0;

  bool _isCurrentFetch(int generation) =>
      mounted && generation == _fetchGeneration;

  Future<void> _fetchData() async {
    final generation = ++_fetchGeneration;
    final section = widget.section;
    final key = "${section.syncId}-${section.itemType.name}-${section.name}";
    if (await _checkCache(section, key, generation)) return;
    try {
      final tracks = await section.func() ?? [];
      // Kept under the key of the section that asked, which it still is.
      if (section.cache) {
        await trackerLibraryCacheRepository.put(key, tracks);
      }
      if (!_isCurrentFetch(generation)) return;
      setState(() {
        _errorMessage = "";
        _tracks = tracks;
        _isLoading = false;
      });
    } catch (e) {
      if (!_isCurrentFetch(generation)) return;
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  /// Whether the fetch is over: answered from the cache, or overtaken by a
  /// later one.
  Future<bool> _checkCache(
    TrackLibrarySection section,
    String key,
    int generation,
  ) async {
    if (section.isSearch || !section.cache) return false;
    final cached = await trackerLibraryCacheRepository.get(key);
    if (!_isCurrentFetch(generation)) return true;
    if (cached == null) return false;
    setState(() {
      _errorMessage = "";
      _tracks = cached;
      _isLoading = false;
    });
    return true;
  }
}

class SuperPrecalculationPolicy extends ExtentPrecalculationPolicy {
  @override
  bool shouldPrecalculateExtents(ExtentPrecalculationContext context) {
    return context.numberOfItems < 100;
  }
}
