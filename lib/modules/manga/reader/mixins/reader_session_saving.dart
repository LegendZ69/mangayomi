import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';

/// Adds reading time to the chapter's history, as
/// `ChapterControllerMixin.setHistoryUpdate` does.
typedef HistoryWriter = Future<void> Function({
  int elapsedSeconds,
  bool moveToChapter,
});

/// Writes where the reader stands and how long it read, also when it goes
/// without [State.dispose]: a desktop quit ends the process first.
mixin ReaderSessionSaving on WidgetsBindingObserver {
  /// Times the reading. What it counted is added to history once.
  final Stopwatch readingStopwatch = Stopwatch();

  /// Writes the page on show as the chapter's place.
  void saveShownPage();

  /// Adds reading time to the chapter's history.
  HistoryWriter get saveHistory;

  /// The page, and the reading time not in history yet. [moveToChapter]
  /// false only adds the time: a newer reader has written its own chapter.
  Future<void> saveSession({bool moveToChapter = true}) async {
    saveShownPage();
    final seconds = readingStopwatch.elapsed.inSeconds;
    // Counted once: a dispose after a quit the system called off adds only
    // what was read since.
    readingStopwatch.reset();
    await saveHistory(elapsedSeconds: seconds, moveToChapter: moveToChapter);
  }

  /// A desktop quit (Cmd+Q, the last window closed): [State.dispose] does
  /// not run when the process exits, and desktop systems never say paused, so
  /// nothing else writes the page read up to.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    try {
      await saveSession();
    } catch (_) {
      // A write that fails must not keep the app from quitting: a throw
      // here answers the exit request with an error, not with exit.
    }
    return AppExitResponse.exit;
  }
}
