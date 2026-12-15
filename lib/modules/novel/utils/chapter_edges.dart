/// Where a reader stands against the edges of a chapter, for the novel
/// reader's next and previous chapter pills. Pure, so it is tested alone.
library;

/// Whether a continuous chapter is scrolled to its end. [slack] absorbs the
/// fraction of a pixel a fling or an animation can stop short by; a chapter
/// shorter than the screen (no extent) is at its end from the start.
bool isAtScrollEnd(double pixels, double maxScrollExtent, {double slack = 2}) {
  return pixels >= maxScrollExtent - slack;
}

/// Whether the page has been pulled past its top by more than [threshold],
/// the bounce a reader makes on purpose rather than at the end of a fling.
bool pulledPastStart(
  double pixels,
  double minScrollExtent, {
  double threshold = 48,
}) {
  return pixels < minScrollExtent - threshold;
}

/// What a paged chapter reports for the page [pageIndex] of a view holding
/// [totalCount] pages and the empty end page after them: whether that is the
/// end page, and the page the progress, the slider and the saved position
/// keep pointing at, which is the last real one while the end page shows.
({bool atEnd, int page}) chapterEndPage(int pageIndex, int totalCount) {
  if (totalCount > 0 && pageIndex >= totalCount) {
    return (atEnd: true, page: totalCount - 1);
  }
  return (atEnd: false, page: pageIndex);
}

/// Lets a "next page" input open the next chapter only once the end has
/// been in view for [hold]: the press that reaches the end, and the next
/// one of a quick run, then do not skip a chapter. Key repeats are already
/// dropped by the keyboard handler; this is the window for taps and the
/// volume buttons.
class ChapterEndGate {
  ChapterEndGate({
    this.hold = const Duration(milliseconds: 500),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration hold;
  final DateTime Function() _clock;
  DateTime? _reachedAt;

  /// Called with the current state on every change: the moment the end is
  /// reached is noted once, and forgotten when the end is left.
  void update({required bool atEnd}) {
    if (!atEnd) {
      _reachedAt = null;
    } else {
      _reachedAt ??= _clock();
    }
  }

  /// Whether the end has been held long enough for a "next page" to leave.
  bool get canAdvance {
    final reachedAt = _reachedAt;
    return reachedAt != null && _clock().difference(reachedAt) >= hold;
  }
}
