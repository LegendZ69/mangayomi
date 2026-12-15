import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/koharu/koharu_bridge_service.dart';
import 'package:mangayomi/services/koharu/koharu_ffi.dart';
import 'package:mangayomi/services/koharu/koharu_matcher.dart';
import 'package:mangayomi/services/koharu/koharu_metadata_reader.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_settings_store.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:path/path.dart' as p;

final koharuSettingsStoreProvider = Provider<KoharuSettingsStore>(
  (ref) => KoharuSettingsStore(),
);

final koharuNativeBridgeProvider = Provider<KoharuNativeBridge>(
  (ref) => const KoharuNativeBridge(),
);

final koharuMetadataReaderProvider = Provider<KoharuMetadataReader>(
  (ref) => const KoharuMetadataReader(),
);

final koharuMatcherProvider = Provider<KoharuMatcher>(
  (ref) => const KoharuMatcher(),
);

final koharuBridgeServiceProvider = Provider<KoharuBridgeService>(
  (ref) => KoharuBridgeService(native: ref.watch(koharuNativeBridgeProvider)),
);

/// Manages persistent [KoharuSettings] stored in `koharu_integration.json`.
class KoharuSettingsNotifier extends AsyncNotifier<KoharuSettings> {
  @override
  Future<KoharuSettings> build() async {
    return ref.read(koharuSettingsStoreProvider).load();
  }

  Future<void> updateSettings(
    KoharuSettings Function(KoharuSettings current) updater,
  ) async {
    final current = state.asData?.value ?? await future;
    final next = updater(current);
    state = AsyncData(next);
    await ref.read(koharuSettingsStoreProvider).save(next);
  }

  Future<void> linkMangaToProject(Manga manga, String projectName) async {
    final key = koharuMangaKey(manga);
    await updateSettings((s) {
      final updated = Map<String, String>.from(s.mangaProjectLinks)
        ..[key] = projectName;
      return s.copyWith(mangaProjectLinks: Map.unmodifiable(updated));
    });
  }

  Future<void> unlinkManga(Manga manga) async {
    final key = koharuMangaKey(manga);
    await updateSettings((s) {
      final updated = Map<String, String>.from(s.mangaProjectLinks)
        ..remove(key);
      return s.copyWith(mangaProjectLinks: Map.unmodifiable(updated));
    });
  }

  Future<void> linkChapterToProject(Chapter chapter, String projectName) async {
    final key = koharuChapterKey(chapter);
    await updateSettings((s) {
      final updated = Map<String, String>.from(s.chapterProjectLinks)
        ..[key] = projectName;
      return s.copyWith(chapterProjectLinks: Map.unmodifiable(updated));
    });
  }

  Future<void> unlinkChapter(Chapter chapter) async {
    final key = koharuChapterKey(chapter);
    await updateSettings((s) {
      final updated = Map<String, String>.from(s.chapterProjectLinks)
        ..remove(key);
      return s.copyWith(chapterProjectLinks: Map.unmodifiable(updated));
    });
  }
}

final koharuSettingsProvider =
    AsyncNotifierProvider<KoharuSettingsNotifier, KoharuSettings>(
      KoharuSettingsNotifier.new,
    );

/// Reads `~/.koharu/config.toml` (model, provider, target language, fonts).
final koharuAppConfigProvider = FutureProvider<KoharuAppConfigInfo>((
  ref,
) async {
  if (!isDesktop) return const KoharuAppConfigInfo();
  final settings = await ref.watch(koharuSettingsProvider.future);
  return ref
      .read(koharuMetadataReaderProvider)
      .readConfigToml(settings.resolvedConfigTomlPath);
});

/// Reports whether Better Koharu GCP.app is installed and currently running.
final koharuAppStatusProvider =
    FutureProvider<({bool installed, bool running})>((ref) async {
      if (!isDesktop) return (installed: false, running: false);
      final settings = await ref.watch(koharuSettingsProvider.future);
      final bridge = ref.read(koharuBridgeServiceProvider);
      final installed = await bridge.isKoharuInstalled(settings);
      final running = installed && await bridge.isKoharuRunning(settings);
      return (installed: installed, running: running);
    });

class _KoharuLifecycleObserver with WidgetsBindingObserver {
  _KoharuLifecycleObserver(this.onResume);
  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      onResume();
    }
  }
}

/// Scans `<app_support>/projects/*.khr`, merges App Support metadata, watches
/// disk changes, and runs a lightweight lock probe so opening or closing a
/// project in Better Koharu GCP updates the `"OPEN"` badge automatically.
class KoharuProjectsNotifier extends AsyncNotifier<List<KoharuProjectInfo>> {
  final List<StreamSubscription<FileSystemEvent>> _watchers = [];
  Timer? _debounce;
  Timer? _lockPollTimer;
  _KoharuLifecycleObserver? _lifecycleObserver;
  bool _probingLocks = false;

  @override
  Future<List<KoharuProjectInfo>> build() async {
    ref.onDispose(_disposeWatchers);
    if (!isDesktop) return const [];
    final settings = await ref.watch(koharuSettingsProvider.future);
    if (!settings.enabled) {
      _disposeWatchers();
      return const [];
    }
    _setupWatchers(settings);
    return _loadProjects(settings);
  }

  Future<void> refresh() async {
    if (!isDesktop) return;
    final settings = await ref.read(koharuSettingsProvider.future);
    if (!settings.enabled) {
      state = const AsyncData([]);
      return;
    }
    try {
      final list = await _loadProjects(settings);
      if (!ref.mounted) return;
      state = AsyncData(list);
      ref.invalidate(koharuAppStatusProvider);
      ref.invalidate(koharuAppConfigProvider);
    } catch (e, st) {
      if (!ref.mounted) return;
      state = AsyncError(e, st);
    }
  }

  /// Lightweight probe of SQLite exclusive locks and `.khr` / `.khr-wal` mtimes.
  /// Immediately clears/sets `"OPEN"` badges when a project is closed or opened
  /// in Better Koharu GCP, without re-parsing untouched `.khr` files.
  Future<void> probeLocksNow() async {
    if (!isDesktop || _probingLocks || !ref.mounted) return;
    final current = state.asData?.value;
    if (current == null) return;

    _probingLocks = true;
    try {
      final settings = ref.read(koharuSettingsProvider).asData?.value;
      if (settings == null || !settings.enabled) return;
      final projectsDir = settings.resolvedProjectsDirectory;
      if (!await Directory(projectsDir).exists()) return;

      final probes = await ref
          .read(koharuNativeBridgeProvider)
          .probeProjectLocks(projectsDir);
      if (!ref.mounted) return;

      final probeByPath = <String, KoharuProjectLockProbe>{
        for (final probe in probes) p.normalize(probe.path): probe,
      };

      // Check if projects were added, removed, or any .khr state file changed.
      if (probeByPath.length != current.length) {
        await refresh();
        return;
      }

      var anyStateChanged = false;
      var anyLockChanged = false;
      var anyClosed = false;
      final updated = <KoharuProjectInfo>[];

      for (final proj in current) {
        final probe = probeByPath[p.normalize(proj.path)];
        if (probe == null || probe.stateModifiedMs > proj.lastModifiedMs) {
          anyStateChanged = true;
          break;
        }
        if (probe.isOpenInKoharu != proj.isOpenInKoharu) {
          anyLockChanged = true;
          if (proj.isOpenInKoharu && !probe.isOpenInKoharu) {
            anyClosed = true;
          }
          updated.add(proj.copyWith(isOpenInKoharu: probe.isOpenInKoharu));
        } else {
          updated.add(proj);
        }
      }

      if (anyStateChanged) {
        await refresh();
        return;
      }

      if (anyLockChanged) {
        // Apply lock change immediately for instant UI responsiveness.
        state = AsyncData(updated);
        ref.invalidate(koharuAppStatusProvider);

        // If a project was just closed in Koharu, also re-read lightweight App Support
        // JSON metadata (e.g. last-pages.json / exports.json / last-runs.json).
        if (anyClosed) {
          final appSupport = await ref
              .read(koharuMetadataReaderProvider)
              .readAppSupport(settings.resolvedAppSupportDirectory);
          if (!ref.mounted) return;
          state = AsyncData([
            for (final proj in updated) appSupport.enrich(proj),
          ]);
        }
      }
    } catch (_) {
      // Keep polling resilient if a folder is momentarily busy.
    } finally {
      _probingLocks = false;
    }
  }

  Future<List<KoharuProjectInfo>> _loadProjects(KoharuSettings settings) async {
    final projectsDir = settings.resolvedProjectsDirectory;
    if (!await Directory(projectsDir).exists()) {
      return const [];
    }
    final native = ref.read(koharuNativeBridgeProvider);
    final metaReader = ref.read(koharuMetadataReaderProvider);

    final rawProjects = await native.scanProjects(projectsDir);
    final appSupport = await metaReader.readAppSupport(
      settings.resolvedAppSupportDirectory,
    );
    return [for (final proj in rawProjects) appSupport.enrich(proj)];
  }

  void _setupWatchers(KoharuSettings settings) {
    _disposeWatchers();
    if (!settings.autoWatchDisk) return;

    void scheduleRefresh() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 700), () {
        unawaited(refresh());
      });
    }

    for (final dirPath in [
      settings.resolvedProjectsDirectory,
      settings.resolvedAppSupportDirectory,
    ]) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      try {
        final sub = dir
            .watch(recursive: true)
            .listen(
              (event) {
                final path = event.path;
                if (path.endsWith('.khr') ||
                    path.endsWith('.khr-wal') ||
                    path.endsWith('.khrproj') ||
                    path.endsWith('.json') ||
                    path.endsWith('project.lock')) {
                  scheduleRefresh();
                }
              },
              onError: (_) {},
              cancelOnError: false,
            );
        _watchers.add(sub);
      } catch (_) {}
    }

    // Periodic lock/mtime probe: POSIX flock unlock on Koharu "Close Project"
    // does not trigger macOS FSEvents, so this catches open/close automatically.
    _lockPollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(probeLocksNow()),
    );

    // Also probe immediately whenever the user switches back into Mangayomi.
    try {
      final observer = _KoharuLifecycleObserver(
        () => unawaited(probeLocksNow()),
      );
      WidgetsBinding.instance.addObserver(observer);
      _lifecycleObserver = observer;
    } catch (_) {
      // Safe no-op in pure Dart unit tests where WidgetsBinding isn't initialized.
    }
  }

  void _disposeWatchers() {
    _debounce?.cancel();
    _debounce = null;
    _lockPollTimer?.cancel();
    _lockPollTimer = null;
    if (_lifecycleObserver != null) {
      try {
        WidgetsBinding.instance.removeObserver(_lifecycleObserver!);
      } catch (_) {}
      _lifecycleObserver = null;
    }
    for (final sub in _watchers) {
      unawaited(sub.cancel());
    }
    _watchers.clear();
  }
}

final koharuProjectsProvider =
    AsyncNotifierProvider<KoharuProjectsNotifier, List<KoharuProjectInfo>>(
      KoharuProjectsNotifier.new,
    );

/// Convenient synchronous lookup of a manga's matched/linked Koharu project
/// using the already-loaded `koharuProjectsProvider` snapshot (zero extra disk I/O).
KoharuProjectInfo? watchMatchedKoharuProject(WidgetRef ref, Manga manga) {
  if (!isDesktop) return null;
  final settings = ref.watch(koharuSettingsProvider).asData?.value;
  if (settings == null || !settings.enabled) return null;
  final projects = ref.watch(koharuProjectsProvider).asData?.value;
  if (projects == null || projects.isEmpty) return null;
  return ref
      .read(koharuMatcherProvider)
      .matchProjectForManga(manga, projects, settings);
}

/// Convenient lookup for a chapter-specific Koharu project (e.g. `<Manga> - <Chapter>`).
KoharuProjectInfo? watchMatchedKoharuChapterProject(
  WidgetRef ref,
  Manga manga,
  Chapter chapter,
) {
  if (!isDesktop) return null;
  final settings = ref.watch(koharuSettingsProvider).asData?.value;
  if (settings == null || !settings.enabled) return null;
  final projects = ref.watch(koharuProjectsProvider).asData?.value;
  if (projects == null || projects.isEmpty) return null;
  return ref
      .read(koharuMatcherProvider)
      .matchProjectForChapter(manga, chapter, projects, settings);
}
