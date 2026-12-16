import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:app_links/app_links.dart';
import 'package:archive/archive.dart';
import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/repositories/custom_button_repository.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/track_repository.dart';
export 'package:mangayomi/repositories/db.dart';
export 'package:mangayomi/services/http/m_client.dart'
    show webViewEnvironment, customDns;
import 'package:mangayomi/models/track.dart' as track;
import 'package:mangayomi/modules/manga/detail/providers/track_state_providers.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/storage_usage.dart';
import 'package:mangayomi/modules/more/settings/browse/providers/browse_state_provider.dart';
import 'package:mangayomi/modules/more/settings/general/providers/general_state_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/modules/main_view/widgets/app_shortcuts_handler.dart';
import 'package:mangayomi/modules/onboarding/onboarding_screen.dart';
import 'package:mangayomi/modules/onboarding/providers/onboarding_state_provider.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/router/router.dart';
import 'package:mangayomi/modules/more/settings/appearance/providers/theme_mode_state_provider.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/utils/legacy_material.dart';
import 'package:mangayomi/services/library_updater.dart';
import 'package:mangayomi/services/sync_server.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/m_extension_server.dart';
import 'package:mangayomi/services/download_manager/m_downloader.dart';
import 'package:mangayomi/src/rust/frb_generated.dart';
import 'package:mangayomi/utils/discord_rpc.dart';
import 'package:mangayomi/services/crash_native.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:mangayomi/utils/client_id.dart';
import 'package:mangayomi/utils/deep_link_gate.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/url_protocol/api.dart';
import 'package:mangayomi/modules/more/settings/appearance/providers/theme_provider.dart';
import 'package:mangayomi/modules/library/widgets/local_scan_report_sheet.dart';
import 'package:mangayomi/modules/library/widgets/library_update_runner.dart';
import 'package:mangayomi/utils/app_lock.dart';
import 'package:mangayomi/services/secure_screen.dart';
import 'package:mangayomi/modules/manga/download/providers/download_provider.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:mangayomi/services/background_work/background_work.dart';
import 'package:mangayomi/services/background_work/download_work.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';
import 'package:mangayomi/modules/more/settings/security/providers/security_state_provider.dart';
import 'package:mangayomi/modules/more/settings/security/app_lock_screen.dart';
import 'package:mangayomi/modules/anime/providers/anime_player_controller_provider.dart'
    show fullscreenProvider;
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/services.dart' show rootBundle, LogicalKeyboardKey;
import 'package:mangayomi/utils/window_geometry.dart';
import 'package:mangayomi/modules/more/settings/general/providers/memory_probe_provider.dart';
import 'package:mangayomi/modules/widgets/memory_overlay.dart';
import 'package:mangayomi/core/app_layers.dart';
import 'package:mangayomi/modules/widgets/app_ui_scale.dart';
import 'package:mangayomi/modules/more/settings/appearance/providers/app_ui_scale_state_provider.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_native_reader_service.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/startup_error_hint.dart';
import 'package:mangayomi/utils/startup_steps.dart';
export 'package:mangayomi/services/discord_rpc.dart' show discordRpc;

void main(List<String> args) async {
  // Zone-level catch-all for anything that slips through both layers
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      // Cap the decoded image cache so a large library grid can't fill the
      // default 100 MB ceiling with full-resolution covers and OOM constrained
      // mobile heaps. Mobile gets a tight 64 MB; desktop keeps 256 MB.
      PaintingBinding.instance.imageCache.maximumSizeBytes = isMobile
          ? 64 << 20
          : 256 << 20;

      // Widget-layer errors (build / layout / paint)
      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.presentError(details); // keep default red-screen in debug
        AppLogger.log(
          'FlutterError: ${details.exceptionAsString()}\n${details.stack}',
          logLevel: LogLevel.error,
        );
        CrashReports.record(
          source: 'FlutterError',
          error: details.exceptionAsString(),
          stack: details.stack,
        );
      };

      // Async errors that escape the Flutter framework (PlatformDispatcher)
      PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        AppLogger.log(
          'PlatformDispatcher error: $error\n$stack',
          logLevel: LogLevel.error,
        );
        CrashReports.record(
          source: 'PlatformDispatcher',
          error: error,
          stack: stack,
        );
        return true; // handled — prevent app termination
      };

      // The native libraries load here. One missing or not loadable on this
      // device threw out of main before runApp, and the app stayed on its
      // launch screen with nothing said: it is shown as the database's is.
      Object? startupError;
      try {
        MediaKit.ensureInitialized();
        await RustLib.init();
        // Detect Android TV / leanback so the UI can branch on form factor.
        // No-op on other platforms. See #729.
        await initIsTv();
        // Expensive worker isolates start lazily on first use instead of
        // delaying the first frame.
        if (!isMobile) {
          await windowManager.ensureInitialized();
          await WindowGeometry.restore();
        }
        if (Platform.isWindows) {
          registerProtocolHandler("mangayomi");
        }
      } catch (e, st) {
        AppLogger.log('Native init failed: $e\n$st', logLevel: LogLevel.error);
        startupError = e;
      }
      final storage = StorageProvider();
      // Don't force the Android "all files access" (MANAGE_EXTERNAL_STORAGE)
      // prompt at launch. The database lives in scoped app storage, so the app
      // can start, browse and read online without it. The permission is still
      // requested lazily by `createDirectorySafely` / `initDB` the first time a
      // public path actually needs to be written (e.g. a download). See #740.
      // Caught errors are kept for everyone, unlike the verbose log behind
      // "Enable logs". Anything raised before this is held in memory and
      // written out here. In app-private storage, which can always be
      // written: the public Mangayomi folder needs all-files access on
      // Android and may be refused on macOS, and a crash kept nowhere is lost.
      unawaited(
        getApplicationSupportDirectory()
            .then((support) async {
              final directory = Directory(p.join(support.path, 'diagnostics'));
              await CrashReports.init(
                directory,
                legacyDirectory: await storage.getDefaultDirectory().catchError(
                  (Object _) => null,
                ),
              );
              // After CrashReports, because a native crash from the last run
              // is recorded into it.
              await NativeCrashHandler.init(directory);
            })
            .catchError((_) {}),
      );
      if (startupError == null) {
        try {
          isar = await storage.initDB(null, inspector: kDebugMode);
        } catch (e, st) {
          AppLogger.log('DB init failed: $e\n$st', logLevel: LogLevel.error);
          startupError = e;
        }
      }
      // The background work notification's buttons reach the app through
      // this port.
      if (Platform.isAndroid) FlutterForegroundTask.initCommunicationPort();
      runApp(
        startupError != null
            ? _StartupErrorApp(error: startupError.toString())
            : ProviderScope(child: MyApp(), retry: (retryCount, error) => null),
      );
      if (startupError == null) unawaited(_postLaunchInit(storage));
    },
    (Object error, StackTrace stack) {
      AppLogger.log(
        'runZonedGuarded error: $error\n$stack',
        logLevel: LogLevel.error,
      );
      CrashReports.record(
        source: 'runZonedGuarded',
        error: error,
        stack: stack,
      );
    },
  );
}

class _StartupErrorApp extends StatelessWidget {
  final String error;
  const _StartupErrorApp({required this.error});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Symbols.error_outline_rounded,
                  fill: 1,
                  size: 64,
                  color: Colors.red,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Failed to start Mangayomi',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                if (startupErrorHint(error) case final hint?) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Text(hint, textAlign: TextAlign.center),
                  ),
                ],
                const SizedBox(height: 8),
                SelectableText(
                  error,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The tracker library cache moved from Hive to Isar. Remove the box Hive
/// left behind, in the directory `Hive.initFlutter` used to open it.
Future<void> _deleteLegacyHiveCache() async {
  try {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Platform.isAndroid
        ? docs.path
        : p.join(
            docs.path,
            isApple ? "databases" : p.join("Mangayomi", "databases"),
          );
    for (final name in ["tracker_library.hive", "tracker_library.lock"]) {
      final file = File(p.join(dir, name));
      if (await file.exists()) await file.delete();
    }
  } catch (error, stackTrace) {
    recordError(error, stack: stackTrace, source: 'main');
  }
}

Future<void> _postLaunchInit(StorageProvider storage) => runStartupSteps([
  ('logger', AppLogger.init),
  (
    'background work',
    () async {
      // Backfills clientId on rows saved before that field existed. Runs on
      // every launch rather than gating on a version check - once caught up
      // it's just six empty indexed lookups, so there's no real cost to
      // checking again.
      unawaited(backfillMissingClientIds());
      unawaited(MDownloader.initializeIsolatePool(poolSize: 6));
      unawaited(_deleteLegacyHiveCache());
    },
  ),
  (
    'discord',
    () async {
      if (!isDesktop || kDebugMode) return;
      await startDiscordRpc(DiscordRPC(applicationId: "1395040506677039157"));
    },
  ),
  ('torrent directory', storage.deleteBtDirectory),
  ('webview server', webviewServer),
  (
    'webview environment',
    () async {
      // Deferred until after runApp() creates the window: on Windows,
      // WebViewEnvironment.create() needs COM initialized on a thread with an
      // active message pump, which doesn't exist yet during main()'s
      // pre-launch setup. Running it here (post-first-frame territory) avoids
      // the "CoInitialize has not been called" PlatformException.
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
      final availableVersion = await WebViewEnvironment.getAvailableVersion();
      if (availableVersion != null) {
        final document = await getApplicationDocumentsDirectory();
        webViewEnvironment = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder: p.join(document.path, 'flutter_inappwebview'),
          ),
        );
      }
    },
  ),
]);

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp>
    with WidgetsBindingObserver, WindowListener {
  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!isMobile) windowManager.addListener(this);
    initializeDateFormatting();
    ref.listenManual(
      secureScreenOnProvider,
      (_, secure) => SecureScreen.apply(secure),
      fireImmediately: true,
    );
    _initBackgroundWork();
    customDns = ref.read(customDnsStateProvider);
    _initDeepLinks();
    _setupMpvConfig();

    // Tracker refresh and the local-library filesystem scan compete with the
    // first paint for network/CPU; run them shortly after the UI is up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 2), () {
        if (!mounted) return;
        _checkTrackerRefresh();
        // Says what it found only when it added series; otherwise a launch
        // stays as quiet as it was.
        unawaited(runLocalScanWithReport(ref, quiet: true));
      });
    });

    // The scheduled library refresh and auto-sync, when due. They go last and
    // stay quiet: launch is already busy, and these walk data or hit network.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 5), () {
        if (!mounted) return;
        unawaited(_autoUpdateLibrary());
        unawaited(autoSyncIfDue(ref));
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!Platform.isIOS ||
          ref.read(autoStartExtensionServerOnLaunchStateProvider)) {
        MExtensionServerPlatform(ref).startServer().then((_) {
          // Said once, so a server file swapped by hand is known to be the
          // one now running.
          if (!MExtensionServerPlatform.takeReplacedLeftover()) return;
          final l10n = navigatorKey.currentContext?.l10n;
          if (l10n == null) return;
          botToast(
            l10n.extension_server_replaced_leftover,
            tone: ShioriToastTone.info,
            second: 5,
          );
        });
      }
      if (ref.read(clearChapterCacheOnAppLaunchStateProvider)) {
        // Watch before calling clearcache to keep it alive, so that _getTotalDiskSpace completes safely
        ref.watch(totalChapterCacheSizeStateProvider);
        ref
            .read(totalChapterCacheSizeStateProvider.notifier)
            .clearCache(showToast: false);
      }
    });
  }

  /// When the app last left the screen, for the lock delay.
  DateTime? _backgroundedAt;

  /// Whether the app is off screen or on its way, on iOS, where a secure
  /// screen is covered so the app switcher's preview shows nothing.
  bool _obscured = false;

  /// The scheduled library refresh, when due; says what it found, if
  /// anything, and starts the download queue when it queued new chapters.
  Future<void> _autoUpdateLibrary() async {
    final result = await autoUpdateLibraryIfDue(ref);
    final l10n = navigatorKey.currentContext?.l10n;
    if (result != null && l10n != null) {
      // Only when it found something, so a quiet launch stays quiet. The run
      // spans every media, so it speaks of chapters.
      announceLibraryUpdate(
        l10n,
        result,
        episodes: false,
        quietWhenNothing: true,
      );
    }
    if (!mounted || (result?.queued ?? 0) == 0) return;
    ref.invalidate(processDownloadsProvider());
    ref.read(processDownloadsProvider());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // iOS takes the app switcher's preview as the app goes inactive.
    if (Platform.isIOS) {
      final obscured = state != AppLifecycleState.resumed;
      if (obscured != _obscured) setState(() => _obscured = obscured);
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (Platform.isLinux) {
        return;
      }
      // Lock the app when going to background (if lock is enabled), or note
      // when it left for a lock delay to count from.
      _backgroundedAt ??= DateTime.now();
      final lockEnabled = ref.read(appLockEnabledStateProvider);
      if (lockEnabled && ref.read(appLockDelayStateProvider) == 0) {
        ref.read(appUnlockedStateProvider.notifier).lock();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (ref.read(appLockEnabledStateProvider) &&
          shouldLockOnResume(
            delayMinutes: ref.read(appLockDelayStateProvider),
            backgroundedAt: _backgroundedAt,
            now: DateTime.now(),
          )) {
        ref.read(appUnlockedStateProvider.notifier).lock();
      }
      _backgroundedAt = null;
      // Launch is the other trigger for the scheduled refresh, so without this
      // a session that stays open for days - a desktop one, typically - would
      // never run one. The interval check makes this a no-op the rest of the
      // time.
      unawaited(_autoUpdateLibrary());
      unawaited(autoSyncIfDue(ref));
      // A server that died while the app was in the background is noticed
      // here, so Browse can offer to start it before a source fails on it.
      if (isDesktop) unawaited(MExtensionServerPlatform(ref).refreshPhase());
    }
  }

  /// System Back while the app is locked. The lock screen covers the app
  /// from outside its navigator, so its PopScope had no route to hold and
  /// Back popped the pages hidden under it. This observer is registered
  /// before the router's, so answering here keeps it from them.
  @override
  Future<bool> didPopRoute() async => _locked;

  bool get _locked =>
      !Platform.isLinux &&
      ref.read(appLockEnabledStateProvider) &&
      !ref.read(appUnlockedStateProvider);

  /// A desktop quit (Cmd+Q, the last window closed). [dispose] does not run
  /// when the process exits, so this is where the extension server's Java
  /// process is stopped; without it, it outlived the app.
  @override
  Future<AppExitResponse> didRequestAppExit() {
    if (!isDesktop) return super.didRequestAppExit();
    return MExtensionServerPlatform.stopForAppExit(
      MExtensionServerPlatform(ref).stopServer,
    );
  }

  @override
  Widget build(BuildContext context) {
    final followSystem = ref.watch(followSystemThemeStateProvider);
    final forcedDark = ref.watch(themeModeStateProvider);
    final themeMode = followSystem
        ? ThemeMode.system
        : (forcedDark ? ThemeMode.dark : ThemeMode.light);
    final locale = ref.watch(l10nLocaleStateProvider);
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      theme: ref.watch(lightThemeProvider),
      darkTheme: ref.watch(darkThemeProvider),
      themeMode: themeMode,
      debugShowCheckedModeBanner: false,
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) {
        Widget content = child ?? const SizedBox.shrink();
        // First launch of a fresh install: the app has no sources of its own,
        // so say so before dropping the user into an empty Browse. Gating here
        // rather than in the router keeps the TV shortcuts, the UI scale and
        // the toast host below wrapping it exactly as they wrap everything else.
        // Fading rather than swapping. The first run used to vanish in a
        // single frame onto whatever the router had underneath it, which is
        // also the frame the browse branch is still building in, so the end of
        // the flow was the roughest part of it.
        final onboarding = !ref.watch(onboardingCompletedStateProvider);
        content = AnimatedSwitcher(
          duration: const Duration(milliseconds: 380),
          // The app fades up over most of the window while the first run
          // holds, then leaves. Crossing them evenly showed both at half
          // strength through the middle, which reads as a flicker.
          switchInCurve: const Interval(0.35, 1, curve: Curves.easeOut),
          switchOutCurve: const Interval(0, 0.5, curve: Curves.easeIn),
          child: onboarding
              ? const OnboardingScreen()
              : KeyedSubtree(key: const ValueKey('app'), child: content),
        );
        // The theme's ground behind every page: a page transition fades the
        // page it leaves, and the window's black showed through on a light
        // theme.
        content = ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: content,
        );
        // On TV, a single-line text field consumes Up/Down for the text cursor,
        // trapping focus so the remote can't reach the surrounding buttons (a
        // dialog's Cancel/Add, etc.). Remap Up/Down to move focus app-wide: a
        // no-op everywhere except inside a text field, where it frees the field.
        if (isTv) {
          content = Shortcuts(
            shortcuts: const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.arrowDown):
                  DirectionalFocusIntent(TraversalDirection.down),
              SingleActivator(LogicalKeyboardKey.arrowUp):
                  DirectionalFocusIntent(TraversalDirection.up),
            },
            child: content,
          );
        }
        // Normalize the TV UI to a fixed reference width so it looks consistent
        // across TVs regardless of the density the device reports. No-op off-TV.
        final scaledChild = AppUiScale(
          scale: ref.watch(appUiScaleStateProvider),
          child: content,
        );
        // bot_toast draws its toasts on the old built-in Material library,
        // as do a few other packages under it.
        final base = LegacyMaterialBridge(
          child: BotToastInit()(context, scaledChild),
        );
        final withBackHandler = !isMobile
            ? MouseBackButtonHandler(router: router, child: base)
            : base;

        final locked =
            !Platform.isLinux &&
            ref.watch(appLockEnabledStateProvider) &&
            !ref.watch(appUnlockedStateProvider);
        // The keys of the library, Browse, Settings and the rest, where a
        // keyboard is the rule; the readers and the player keep their own.
        final withShortcuts = isDesktop
            ? AppShortcutsHandler(
                router: router,
                enabled: !onboarding && !locked,
                child: withBackHandler,
              )
            : withBackHandler;
        return AppLayers(
          app: withShortcuts,
          covers: [
            if (locked) const AppLockScreen(key: ValueKey(AppLockScreen)),
            // Above the lock screen, because a measurement is not worth
            // taking if navigating away ends it.
            if (ref.watch(memoryOverlayVisibleProvider))
              MemoryOverlay(
                key: const ValueKey(MemoryOverlay),
                probe: ref.read(memoryProbeProvider),
                onClose: () =>
                    ref.read(memoryOverlayVisibleProvider.notifier).set(false),
              ),
            // Over everything, so the app switcher shows none of it.
            if (_obscured && ref.watch(secureScreenOnProvider))
              ColoredBox(
                key: const ValueKey('secure screen cover'),
                color: Theme.of(context).scaffoldBackgroundColor,
              ),
          ],
        );
      },
      routeInformationParser: router.routeInformationParser,
      routerDelegate: router.routerDelegate,
      routeInformationProvider: router.routeInformationProvider,
      title: 'MangaYomi',
      scrollBehavior: AllowScrollBehavior(),
    );
  }

  /// The notification shown while the app works in the background, and
  /// what its buttons do.
  void _initBackgroundWork() {
    DownloadWork.instance.start();
    FlutterForegroundTask.addTaskDataCallback(BackgroundWork.handleAction);
    BackgroundWork.onAction = (action) {
      switch (action) {
        case 'stop_library_update':
          ref.read(libraryUpdateProvider.notifier).requestCancel();
        case 'cancel_downloads':
          for (final id in scheduledDownloads.value) {
            chapterRepository.findByIdSync(id)?.cancelDownloads(id);
          }
      }
    };
  }

  @override
  void dispose() {
    DownloadWork.instance.dispose();
    FlutterForegroundTask.removeTaskDataCallback(BackgroundWork.handleAction);
    WidgetsBinding.instance.removeObserver(this);
    if (!isMobile) {
      windowManager.removeListener(this);
      WindowGeometry.save();
    }
    MExtensionServerPlatform(ref).stopServer();
    _linkSubscription?.cancel();
    discordRpc?.destroy();
    stopwebviewServer();
    AppLogger.dispose();
    super.dispose();
  }

  // Linux emits `resize`/`move` while the window is being resized or moved;
  // Windows and macOS emit `resized`/`moved` once it settles. Handle both, or
  // the geometry is never saved on Linux and the window size is not remembered.
  @override
  void onWindowResize() => WindowGeometry.save();

  @override
  void onWindowResized() => WindowGeometry.save();

  @override
  void onWindowMove() => WindowGeometry.save();

  @override
  void onWindowMoved() => WindowGeometry.save();

  // The player's full-screen state follows the window, which the system's
  // own button and shortcut also change: its toggle otherwise showed the
  // wrong state and its first press did nothing.
  @override
  void onWindowEnterFullScreen() =>
      ref.read(fullscreenProvider.notifier).state = true;

  @override
  void onWindowLeaveFullScreen() =>
      ref.read(fullscreenProvider.notifier).state = false;

  @override
  void onWindowClose() {
    WindowGeometry.save();
    // Workaround for libepoxy error when closing app; caused by media-kit
    if (Platform.isLinux) {
      // exit() skips the plugin's own cleanup, so the extension server is
      // signalled first; not awaited, the workaround needs the exit now.
      MExtensionServerPlatform.stopOwnedServerNow();
      exit(0);
    }
  }

  late final _deepLinks = DeepLinkGate(
    isReady: () {
      final context = navigatorKey.currentContext;
      return mounted &&
          ref.read(onboardingCompletedStateProvider) &&
          context != null &&
          context.mounted;
    },
    deliver: _handleDeepLink,
  );

  Future<void> _initDeepLinks() async {
    _appLinks = AppLinks();
    // A link held during the first run is shown once it is over, in the frame
    // after, when the router's navigator is there for its dialog. One held
    // before the first frame, once that frame is done.
    ref.listenManual(onboardingCompletedStateProvider, (_, completed) {
      if (!completed) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _deepLinks.retry());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _deepLinks.retry());
    _linkSubscription = _appLinks.uriLinkStream.listen(_deepLinks.receive);
  }

  Future<void> _handleDeepLink(Uri uri) async {
    switch (uri.host) {
      case "add-repo":
        final repoName = uri.queryParameters["repo_name"];
        final repoUrl = uri.queryParameters["repo_url"];
        final mangaRepoUrls = uri.queryParametersAll["manga_url"];
        final animeRepoUrls = uri.queryParametersAll["anime_url"];
        final novelRepoUrls = uri.queryParametersAll["novel_url"];
        final context = navigatorKey.currentContext;
        if (context == null || !context.mounted) return;
        final l10n = context.l10n;
        // repo_name and repo_url are only labels the link chooses for
        // itself; the *_url lists are what actually gets installed. Show
        // those, or a link can borrow a trusted repo's name for its own.
        final sourcesToAdd = [
          for (final url in mangaRepoUrls ?? const <String>[])
            (l10n.manga, url),
          for (final url in animeRepoUrls ?? const <String>[])
            (l10n.anime, url),
          for (final url in novelRepoUrls ?? const <String>[])
            (l10n.novel, url),
        ];
        if (sourcesToAdd.isEmpty) return;
        showDialog(
          context: navigatorKey.currentContext!,
          builder: (BuildContext context) {
            return ShioriDialog(
              title: l10n.add_repo,
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.label_value(l10n.name, repoName ?? l10n.unknown)),
                    const SizedBox(height: 8),
                    Text(l10n.label_value(l10n.url, repoUrl ?? l10n.unknown)),
                    const SizedBox(height: 16),
                    Text(l10n.add_repo_sources_to_add),
                    const SizedBox(height: 4),
                    for (final (type, url) in sourcesToAdd)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: SelectableText(l10n.label_value(type, url)),
                      ),
                    const SizedBox(height: 16),
                    Text(
                      l10n.add_repo_warning,
                      style: TextStyle(
                        color: context.shiori.color.error.foreground,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                ShioriButton.quiet(
                  label: l10n.cancel,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                ShioriButton(
                  label: l10n.add,
                  onPressed: () async {
                    if (context.mounted) Navigator.of(context).pop();

                    final toAdd = await reposToAddFromLink(
                      urls: {
                        ItemType.manga: mangaRepoUrls ?? const [],
                        ItemType.anime: animeRepoUrls ?? const [],
                        ItemType.novel: novelRepoUrls ?? const [],
                      },
                      current: (type) =>
                          ref.read(extensionsRepoStateProvider(type)),
                      resolve: (url) =>
                          ref.read(getRepoInfosProvider(jsonUrl: url).future),
                    );
                    if (toAdd == null) {
                      botToast(l10n.unsupported_repo);
                      return;
                    }
                    for (final MapEntry(key: type, value: repos)
                        in toAdd.entries) {
                      await ref
                          .read(extensionsRepoStateProvider(type).notifier)
                          .set([
                            ...ref.read(extensionsRepoStateProvider(type)),
                            ...repos,
                          ]);
                    }
                    botToast(l10n.repo_added);
                  },
                ),
              ],
            );
          },
        );
        break;
      case "add-button":
        final buttonDataRaw = uri.queryParametersAll["button"];
        final context = navigatorKey.currentContext;
        if (context == null || !context.mounted || buttonDataRaw == null) {
          return;
        }
        final l10n = context.l10n;
        for (final buttonRaw in buttonDataRaw) {
          final Object? buttonData;
          try {
            buttonData = jsonDecode(utf8.decode(base64.decode(buttonRaw)));
          } catch (_) {
            continue;
          }
          if (buttonData is Map<String, dynamic>) {
            final customButton = CustomButton.fromJson(buttonData);
            // The button's code becomes an mpv Lua script, which can touch
            // the filesystem and spawn processes. Show every line of it
            // before it is saved, not just the title the link picked.
            final codeSections = [
              (l10n.custom_buttons_js_code, customButton.codePress),
              (l10n.custom_buttons_js_code_long, customButton.codeLongPress),
              (l10n.custom_buttons_startup, customButton.codeStartup),
            ].where((s) => s.$2?.trim().isNotEmpty ?? false);
            await showDialog(
              context: navigatorKey.currentContext!,
              builder: (BuildContext context) {
                return ShioriDialog(
                  title: l10n.custom_buttons_add,
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.label_value(
                            l10n.name,
                            customButton.title ?? l10n.unknown,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          l10n.custom_buttons_add_warning,
                          style: TextStyle(
                            color: context.shiori.color.error.foreground,
                          ),
                        ),
                        for (final (label, code) in codeSections) ...[
                          const SizedBox(height: 16),
                          Text(label),
                          const SizedBox(height: 4),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(8),
                            color: context.shiori.color.ink2,
                            child: SelectableText(
                              code!,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  actions: [
                    ShioriButton.quiet(
                      label: l10n.cancel,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    ShioriButton(
                      label: l10n.add,
                      onPressed: () async {
                        if (context.mounted) Navigator.of(context).pop();
                        final pos = await customButtonRepository.count();
                        await customButtonRepository.save(
                          customButton
                            ..pos = pos
                            ..isFavourite = false
                            ..id = null,
                        );
                        botToast(l10n.custom_buttons_added);
                      },
                    ),
                  ],
                );
              },
            );
          }
        }
        break;
      case "koharu":
        await _handleKoharuDeepLink(uri);
        break;
      default:
    }
  }

  Future<void> _handleKoharuDeepLink(Uri uri) async {
    final action = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.first.toLowerCase()
        : 'locate';
    final rawName = (uri.queryParameters['name'] ?? '').trim();
    final rawPath = (uri.queryParameters['path'] ?? '').trim();
    final pageParam = int.tryParse((uri.queryParameters['page'] ?? '').trim());

    final settings = await ref.read(koharuSettingsProvider.future);

    // Silent background sync when a project is deleted in Better Koharu:
    // drop matching local-source entries & hidden reader backing rows without
    // stealing focus.
    if (action == 'deleted') {
      if (rawName.isNotEmpty) {
        await deleteLocalSourceForProjectName(
          ref: ref,
          projectName: rawName,
          settings: settings,
        );
      }
      if (rawPath.isNotEmpty) {
        try {
          final readerManga = mangaRepository.findBySourceLinkAndItemType(
            KoharuNativeReaderService.koharuSourceName,
            rawPath,
            ItemType.manga,
          );
          if (readerManga != null) {
            await mangaRepository.removeFromLibrary(readerManga);
          }
        } catch (_) {}
      }
      try {
        await ref.read(koharuProjectsProvider.notifier).refresh();
      } catch (_) {}
      return;
    }

    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    if (!isMobile) {
      try {
        await windowManager.show();
        await windowManager.focus();
      } catch (_) {}
    }

    final native = ref.read(koharuNativeBridgeProvider);
    final matcher = ref.read(koharuMatcherProvider);

    KoharuProjectInfo? project;
    final candidates = <String>[
      if (rawPath.isNotEmpty) rawPath,
      if (rawName.isNotEmpty)
        p.join(settings.resolvedProjectsDirectory, '$rawName.khr'),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) {
        try {
          project = await native.inspectProject(candidate);
          break;
        } catch (_) {}
      }
    }
    if (project == null && rawName.isNotEmpty) {
      final listed =
          ref.read(koharuProjectsProvider).asData?.value ??
          await ref
              .read(koharuProjectsProvider.future)
              .catchError((_) => const <KoharuProjectInfo>[]);
      project = matcher.matchProjectByTitle(rawName, listed);
    }

    final List<Manga> allMangas = () {
      try {
        return mangaRepository.getAll();
      } catch (_) {
        return const <Manga>[];
      }
    }();

    Manga? linkedManga;
    if (project != null) {
      linkedManga = matcher
          .matchMangasForProject(project, allMangas, settings)
          .firstOrNull;
    } else if (rawName.isNotEmpty) {
      final synthetic = KoharuProjectInfo(
        name: rawName,
        path: rawPath.isNotEmpty ? rawPath : rawName,
        documentId: '',
        revision: 0,
        pageOrderEpoch: 0,
        pageCount: 0,
        detectedPageCount: 0,
        ocrPageCount: 0,
        inpaintedPageCount: 0,
        translatedPageCount: 0,
        totalTextBlocks: 0,
        translatedTextBlocks: 0,
        lastModifiedMs: 0,
        isOpenInKoharu: false,
      );
      linkedManga = matcher
          .matchMangasForProject(synthetic, allMangas, settings)
          .firstOrNull;
    }

    if (!context.mounted) return;
    final router = ref.read(routerProvider);
    final query = rawName.isNotEmpty ? rawName : (project?.name ?? '');

    if (action == 'local') {
      unawaited(router.push('/localSource', extra: (ItemType.manga, query)));
      return;
    }

    if (action == 'read') {
      if (project != null) {
        await openKoharuInNativeReader(
          context: context,
          ref: ref,
          project: project,
          initialPageIndex: pageParam,
          linkedManga: linkedManga,
        );
        return;
      }
      if (linkedManga?.id != null) {
        botToast(
          'Opening linked manga "$rawName" in library',
          tone: ShioriToastTone.info,
          second: 3,
        );
        unawaited(router.push('/manga-reader/detail', extra: linkedManga!.id!));
        return;
      }
      botToast(
        rawName.isNotEmpty
            ? 'Could not find Koharu project "$rawName"'
            : 'Could not find Koharu project',
        tone: ShioriToastTone.warning,
        second: 4,
      );
      unawaited(router.push('/localSource', extra: (ItemType.manga, query)));
      return;
    }

    // Default / `locate`: open linked library manga if matched, else open Local Source filtered to project.
    if (linkedManga?.id != null) {
      unawaited(router.push('/manga-reader/detail', extra: linkedManga!.id!));
      return;
    }
    unawaited(router.push('/localSource', extra: (ItemType.manga, query)));
  }

  Future<void> _setupMpvConfig() async {
    try {
      final provider = StorageProvider();
      final dir = await provider.getMpvDirectory();
      final mpvFile = File(p.join(dir!.path, 'mpv.conf'));
      final inputFile = File(p.join(dir.path, 'input.conf'));
      final filesMissing =
          !(await mpvFile.exists()) && !(await inputFile.exists());
      if (filesMissing) {
        final bytes = await rootBundle.load("assets/mangayomi_mpv.zip");
        final archive = ZipDecoder().decodeBytes(bytes.buffer.asUint8List());
        final shadersDir = Directory(p.join(dir.path, 'shaders'));
        final scriptsDir = Directory(p.join(dir.path, 'scripts'));
        await Future.wait([
          shadersDir.create(recursive: true),
          scriptsDir.create(recursive: true),
        ]);

        final List<Future> writes = [];
        for (final file in archive.files) {
          final name = file.name;
          if (name == "mpv.conf") {
            writes.add(mpvFile.writeAsBytes(file.content));
          } else if (name == "input.conf") {
            writes.add(inputFile.writeAsBytes(file.content));
          } else if (name.startsWith("shaders/") && name.endsWith(".glsl")) {
            final shaderFile = File(p.join(shadersDir.path, p.basename(name)));
            writes.add(shaderFile.writeAsBytes(file.content));
          } else if (name.startsWith("scripts/") &&
              (name.endsWith(".js") || name.endsWith(".lua"))) {
            final scriptFile = File(p.join(scriptsDir.path, p.basename(name)));
            writes.add(scriptFile.writeAsBytes(file.content));
          }
        }
        await Future.wait(writes);
      }
    } catch (e) {
      // Best-effort: on Android the mpv config dir is in shared storage, which
      // may not be writable until the all-files permission is granted (now
      // requested lazily, not forced at launch). Skip setup rather than throw;
      // it's retried on a later launch once the directory is writable. See #740.
      if (kDebugMode) debugPrint('mpv config setup skipped: $e');
    }
  }

  Future<void> _checkTrackerRefresh() async {
    final prefs = await trackRepository.getAllPreferencesWithSyncId();
    for (final pref in prefs) {
      final temp = track.Track(
        syncId: pref.syncId,
        status: track.TrackStatus.completed,
      );
      ref
          .read(
            trackStateProvider(
              track: temp,
              itemType: null,
              widgetRef: ref,
            ).notifier,
          )
          .checkRefresh();
    }
  }
}

/// What an add-repo link adds, by library: each of [urls] resolved by
/// [resolve] as Settings resolves an address typed in, and saved under the
/// index address it resolved to. The link checked them on its own, taking only
/// a plain JSON list of sources, so a store Settings adds (a .pb, an index
/// object, a folder address) was "unsupported" from a link. Those already in
/// [current] are left out. Null, so nothing is added, when one of them is not
/// a repository.
@visibleForTesting
Future<Map<ItemType, List<Repo>>?> reposToAddFromLink({
  required Map<ItemType, List<String>> urls,
  required List<Repo> Function(ItemType type) current,
  required Future<Repo?> Function(String url) resolve,
}) async {
  String? key(String? url) {
    final clean = url?.trim().toLowerCase();
    if (clean == null || !clean.endsWith('/')) return clean;
    return clean.substring(0, clean.length - 1);
  }

  final toAdd = <ItemType, List<Repo>>{};
  for (final MapEntry(key: type, value: typeUrls) in urls.entries) {
    final known = {for (final repo in current(type)) key(repo.jsonUrl)};
    for (final url in typeUrls) {
      final repo = await resolve(url);
      if (repo == null) return null;
      final keys = {key(url), key(repo.jsonUrl)}..remove(null);
      if (keys.any(known.contains)) continue;
      known.addAll(keys);
      (toAdd[type] ??= []).add(repo);
    }
  }
  return toAdd;
}

@visibleForTesting
class MouseBackButtonHandler extends StatelessWidget {
  final GoRouter router;
  final Widget child;

  const MouseBackButtonHandler({
    super.key,
    required this.router,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (event) {
        // As system Back does: router.pop() popped unconditionally, closing
        // the busy dialog of a restore, a confirmation that must be
        // answered, or a web view rather than going back in it. canPop()
        // first, as popRoute() reads the current match, which there is none
        // of while the first run covers the router.
        if (event.buttons & kBackMouseButton != 0 && router.canPop()) {
          unawaited(router.routerDelegate.popRoute());
        }
      },
      child: child,
    );
  }
}

class AllowScrollBehavior extends MaterialScrollBehavior {
  // This allows the scrollable widgets to be scrolled with touch, mouse, stylus,
  // inverted stylus, trackpad, and unknown pointer devices.
  // This is useful for accessibility purposes, such as when using VoiceAccess,
  // which sends pointer events with unknown type when scrolling scrollables.
  // This is also useful for desktop platforms, where touch, stylus, and trackpad
  // interactions are common, and we want to ensure a consistent scrolling experience
  // across all devices.
  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.unknown,
  };
}
