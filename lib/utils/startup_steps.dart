import 'package:mangayomi/utils/error_toast.dart';

/// Runs [steps] in order, each on its own: one that fails is recorded under
/// its name and the next still runs. As one chain, a log file that could not
/// be created, or a torrent file still locked, ended it there, and the
/// webview server the Cloudflare challenges go through never started.
Future<void> runStartupSteps(
  List<(String, Future<void> Function())> steps,
) async {
  for (final (name, step) in steps) {
    try {
      await step();
    } catch (error, stack) {
      recordError(error, stack: stack, source: 'startup: $name');
    }
  }
}
