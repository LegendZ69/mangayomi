import 'package:bot_toast/bot_toast.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/core/navigation/app_navigator.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/download/providers/download_provider.dart';
import 'package:mangayomi/modules/updates/providers/updates_last_seen_provider.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/library_updater.dart';
import 'package:mangayomi/services/update_errors_provider.dart';
import 'package:mangayomi/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:shiori/shiori.dart';

Future<void> updateLibrary({
  required WidgetRef ref,
  required BuildContext context,
  required List<Manga> mangaList,
  required ItemType itemType,
  bool wholeLibrary = false,
}) async {
  final itemtype = itemType.name[0].toUpperCase() + itemType.name.substring(1);
  AppLogger.log("Starting $itemtype library update...");
  if (mangaList.isEmpty) {
    AppLogger.log("$itemtype library is empty. Nothing to update.");
    return;
  }
  // Don't start a second concurrent run.
  if (ref.read(libraryUpdateProvider).running) return;
  // The run can outlast the widget that started it: a category tab, a
  // library body rebuilt when search opens, a branch Android TV unmounts on
  // leaving its tab. A WidgetRef throws once its element is gone, which used
  // to skip end() below and leave the update "running" until the app was
  // restarted. So everything needed after the first await is taken now, and
  // the providers are reached through the container.
  final container = ProviderScope.containerOf(context, listen: false);
  final updater = container.read(libraryUpdateProvider.notifier);
  final l10n = context.l10n;
  final alignY = !context.isTablet ? 0.85 : 1.0;
  updater.begin();
  botToast(
    l10n.updating_library("0", "0", "0"),
    fontSize: 13, // shiori: compact toast typography for library update HUD
    second: 30,
    alignY: alignY,
  );
  final LibraryUpdateResult result;
  try {
    result = await updater.runUpdate(
      mangaList: mangaList,
      itemtype: itemtype,
      wholeLibrary: wholeLibrary,
      onProgress: (done, failed, total) {
        botToast(
          l10n.updating_library(done, failed, total),
          fontSize:
              13, // shiori: compact toast typography for library update HUD
          second: 10,
          alignY: alignY,
          animationDuration: 0,
          dismissDirections: [DismissDirection.none],
          onlyOne: false,
        );
      },
    );
    if (result.queued > 0) {
      container.invalidate(processDownloadsProvider());
      container.read(processDownloadsProvider());
    }
  } finally {
    // Also when the run threw: nothing else ends it.
    updater.end();
  }
  final failures = result.failures;
  final failed = failures.length;
  await Future.delayed(const Duration(seconds: 1));
  BotToast.cleanAll();
  announceLibraryUpdate(
    l10n,
    result,
    episodes: itemType == ItemType.anime,
    alignY: alignY,
  );
  // Persist this run's failures (empty list clears any previous ones) so they
  // can be reviewed and migrated away later from the Updates tab's error
  // screen, in addition to the dialog below.
  container.read(updateErrorsProvider.notifier).set(failures);
  if (context.mounted && failures.isNotEmpty) {
    // Show the failures in a dismissible dialog rather than a transient toast,
    // so the list can be reviewed at the user's pace and isn't missed when many
    // entries fail. See #623.
    await showDialog(
      context: context,
      builder: (context) => ShioriDialog(
        title: context.l10n.update_failed_count(failed),
        content: SizedBox(
          width: context.width(0.8),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: context.height(0.5)),
            // ListView.builder so rows are built lazily - a large library with
            // many failed updates won't build one widget per entry up front.
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: failures.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text("• ${failures[index].name}"),
              ),
            ),
          ),
        ),
        actions: [
          ShioriButton(
            label: context.l10n.ok,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}

/// The line a library update ends on: what it found, or that it found
/// nothing. Null when there is nothing worth saying, which with
/// [quietWhenNothing] is a run that found nothing.
String? libraryUpdateSummary(
  AppLocalizations l10n,
  LibraryUpdateResult result, {
  required bool episodes,
  bool quietWhenNothing = false,
}) {
  if (result.newChapters <= 0) {
    if (quietWhenNothing) return null;
    return episodes
        ? l10n.library_update_no_new_episodes
        : l10n.library_update_no_new_chapters;
  }
  // At least one series, whatever was counted: "3 new chapters in 0 series"
  // would read as a bug.
  final series = result.seriesWithNew < 1 ? 1 : result.seriesWithNew;
  return episodes
      ? l10n.library_update_found_episodes(result.newChapters, series)
      : l10n.library_update_found_chapters(result.newChapters, series);
}

/// Says how a library update ended, with a way to Updates when it found
/// something; the run used to end on a toast that simply vanished.
void announceLibraryUpdate(
  AppLocalizations l10n,
  LibraryUpdateResult result, {
  required bool episodes,
  bool quietWhenNothing = false,
  double alignY = 0.99,
}) {
  final summary = libraryUpdateSummary(
    l10n,
    result,
    episodes: episodes,
    quietWhenNothing: quietWhenNothing,
  );
  if (summary == null) return;
  final found = result.newChapters > 0;
  botToast(
    summary,
    second: found ? 6 : 3,
    alignY: alignY,
    tone: found ? ShioriToastTone.success : ShioriToastTone.info,
    actions: [
      // Not from Updates itself, where the new chapters are already listed.
      if (found && !isUpdatesLocation(_currentLocation()))
        ShioriToastAction(
          l10n.updates,
          () => navigatorKey.currentContext?.go('/updates'),
        ),
    ],
  );
}

/// Where the app is, read from the router above the root navigator; null
/// before it exists.
String? _currentLocation() {
  final context = navigatorKey.currentContext;
  if (context == null) return null;
  return GoRouter.maybeOf(context)?.routerDelegate.currentConfiguration.uri
      .toString();
}
