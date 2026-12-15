import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/novel/novel_reader_controller_provider.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';
import 'package:mangayomi/modules/novel/utils/chapter_edges.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/modules/novel/widgets/novel_html_content.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:shiori/shiori.dart';

/// Encapsulates discrete-page/double-page spread pagination caching,
/// mode-transition progress preservation, and Text-to-Speech (TTS)
/// synchronization for the Novel Reader.
mixin NovelPaginationAndTtsMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  // ── Host State Contract ───────────────────────────────────────────────────
  Chapter get chapter;
  EpubNovel? get epubBook;
  NovelReaderController get readerController;
  ScrollController get scrollController;
  StreamController<double> get rebuildDetail;
  double get offset;
  set offset(double value);
  double get maxOffset;
  set maxOffset(double value);
  bool get scrolled;
  set scrolled(bool value);
  bool get scrollRestoreScheduled;
  set scrollRestoreScheduled(bool value);

  // ── Pagination State ──────────────────────────────────────────────────────
  PageMode? lastEffectivePageMode;
  ReaderMode? lastReaderMode;
  late final PageController spreadController = PageController();
  int currentSpreadIndex = 0;
  NovelPaginationResult? cachedPagination;
  String? _cachedPaginationHtml;
  double? _cachedPaginationWidth;
  double? _cachedPaginationHeight;
  int? _cachedPaginationFontSize;
  double? _cachedPaginationLineHeight;
  int? _cachedPaginationPadding;
  String? _cachedPaginationFontFamily;
  bool? _cachedPaginationRemoveExtraSpacing;
  TextAlign? _cachedPaginationTextAlign;

  /// Whether the reader stands at the end of the chapter: the scroll at its
  /// end, or the empty page after the last one. Shows the next chapter pill.
  final ValueNotifier<bool> atChapterEnd = ValueNotifier(false);

  // ── TTS State ─────────────────────────────────────────────────────────────
  bool get ttsSupported => !Platform.isLinux;
  bool showTts = false;
  String? currentHtmlContent;

  /// How long the current chapter takes to read, worked out once when its
  /// text arrives, for the time left beside the progress slider.
  double? chapterMinutes;
  final ValueNotifier<({int paragraph, int wordStart, int wordEnd})>
  ttsProgress = ValueNotifier((paragraph: -1, wordStart: -1, wordEnd: -1));
  int ttsTotalBlocks = 0;
  StreamSubscription<int>? _ttsIndexSub;
  StreamSubscription<TtsState>? _ttsStateSub;
  StreamSubscription<TtsWordProgress>? _ttsWordSub;

  void initTtsSubscriptions() {
    _ttsIndexSub = NovelTtsService.instance.paragraphIndexStream.listen((i) {
      // stop() rewinds the service to paragraph 0 and says so here. That is
      // no paragraph being read: followed, it took the reader back to the
      // top of the chapter, the position leaving then saved.
      if (NovelTtsService.instance.state == TtsState.stopped) return;
      ttsProgress.value = (paragraph: i, wordStart: -1, wordEnd: -1);
      scrollToTtsParagraph(i);
      if (lastEffectivePageMode == PageMode.doublePage &&
          cachedPagination != null) {
        final targetSpread = cachedPagination!.spreadForBlock(i);
        if (spreadController.hasClients && targetSpread != currentSpreadIndex) {
          currentSpreadIndex = targetSpread;
          spreadController.animateToPage(
            targetSpread,
            duration: ShioriMotion.enter,
            curve: Curves.easeInOut,
          );
        }
      }
    });
    _ttsStateSub = NovelTtsService.instance.stateStream.listen((s) {
      if (s == TtsState.stopped) {
        ttsProgress.value = (paragraph: -1, wordStart: -1, wordEnd: -1);
      }
    });
    _ttsWordSub = NovelTtsService.instance.wordProgressStream.listen((wp) {
      ttsProgress.value = (
        paragraph: wp.paragraphIndex,
        wordStart: wp.startOffset,
        wordEnd: wp.endOffset,
      );
    });
  }

  void updatePaginatedOffsetBeforeDispose(ReaderMode readerMode) {
    if (!readerMode.isContinuous &&
        cachedPagination != null &&
        cachedPagination!.pageCount > 0) {
      // Left from the end page: read to the end, also a chapter of a single
      // page or spread, whose own progress is 0.
      final progress = atChapterEnd.value
          ? 1.0
          : lastEffectivePageMode == PageMode.doublePage
          ? cachedPagination!.progressForSpread(currentSpreadIndex)
          : cachedPagination!.progressForPage(currentSpreadIndex);
      offset = progress * (maxOffset > 0 ? maxOffset : 100);
      maxOffset = (maxOffset > 0 ? maxOffset : 100);
    }
  }

  void disposePaginationAndTts() {
    spreadController.dispose();
    atChapterEnd.dispose();
    _ttsIndexSub?.cancel();
    _ttsStateSub?.cancel();
    _ttsWordSub?.cancel();
    ttsProgress.dispose();
    NovelTtsService.instance.stop();
  }

  void scrollToTtsParagraph(int index) {
    if (!scrollController.hasClients || ttsTotalBlocks <= 0) return;
    final maxScroll = scrollController.position.maxScrollExtent;
    final targetOffset = (index / ttsTotalBlocks) * maxScroll;
    scrollController.animateTo(
      targetOffset.clamp(0.0, maxScroll),
      duration: ShioriMotion.enter,
      curve: Curves.easeInOut,
    );
  }

  void syncPaginationModeTransition({
    required PageMode effectivePageMode,
    required ReaderMode readerMode,
    required ValueNotifier<bool> autoScroll,
    required VoidCallback stopAutoScroll,
    required VoidCallback startAutoScroll,
  }) {
    final prevEffectiveMode = lastEffectivePageMode ?? effectivePageMode;
    final prevReaderMode = lastReaderMode ?? readerMode;
    if (prevEffectiveMode != effectivePageMode ||
        prevReaderMode != readerMode) {
      // The new layout says again where the reader stands once it is built.
      atChapterEnd.value = false;
      if (!readerMode.isContinuous) {
        autoScroll.value = false;
        stopAutoScroll();
        final double progress;
        if (prevReaderMode.isContinuous) {
          progress = maxOffset > 0 ? (offset / maxOffset).clamp(0.0, 1.0) : 0.0;
        } else if (cachedPagination != null &&
            cachedPagination!.pageCount > 0) {
          progress = prevEffectiveMode == PageMode.doublePage
              ? cachedPagination!.progressForSpread(currentSpreadIndex)
              : cachedPagination!.progressForPage(currentSpreadIndex);
        } else {
          progress = maxOffset > 0 ? (offset / maxOffset).clamp(0.0, 1.0) : 0.0;
        }
        cachedPagination = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (cachedPagination != null && spreadController.hasClients) {
            final targetSpread = effectivePageMode == PageMode.doublePage
                ? cachedPagination!.spreadForProgress(progress)
                : cachedPagination!.pageForProgress(progress);
            currentSpreadIndex = targetSpread;
            spreadController.jumpToPage(targetSpread);
          }
        });
      } else {
        // The pages only say where the reader was when it was paged: kept
        // from an earlier paged spell, they are not where it is now.
        final progress =
            !prevReaderMode.isContinuous &&
                cachedPagination != null &&
                cachedPagination!.pageCount > 0
            ? (prevEffectiveMode == PageMode.doublePage
                  ? cachedPagination!.progressForSpread(currentSpreadIndex)
                  : cachedPagination!.progressForPage(currentSpreadIndex))
            : (maxOffset > 0 ? (offset / maxOffset).clamp(0.0, 1.0) : 0.0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (scrollController.hasClients) {
            final targetOffset =
                progress * scrollController.position.maxScrollExtent;
            scrollController.jumpTo(targetOffset);
            if (autoScroll.value) {
              startAutoScroll();
            }
          }
        });
      }
    }
    // On every build, the first included: the spread mapping on leaving, the
    // TTS page follow and the next mode change all read these.
    lastEffectivePageMode = effectivePageMode;
    lastReaderMode = readerMode;
  }

  Widget buildPaginatedSpreadView({
    required PageMode effectivePageMode,
    required String htmlData,
    required int fontSize,
    required double lineHeight,
    required int padding,
    required String? fontFamily,
    required bool removeExtraSpacing,
    required TextAlign textAlignEnum,
    required Color parsedTextColor,
    required Color parsedBackgroundColor,
    required ({int paragraph, int wordStart, int wordEnd}) tts,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDouble = effectivePageMode == PageMode.doublePage;
        final singlePageWidth = isDouble
            ? (constraints.maxWidth - 1.0) / 2
            : constraints.maxWidth;
        final pageHeight = constraints.maxHeight;

        if (cachedPagination == null ||
            _cachedPaginationWidth != singlePageWidth ||
            _cachedPaginationHeight != pageHeight ||
            _cachedPaginationFontSize != fontSize ||
            _cachedPaginationLineHeight != lineHeight ||
            _cachedPaginationPadding != padding ||
            _cachedPaginationHtml != htmlData ||
            _cachedPaginationFontFamily != fontFamily ||
            _cachedPaginationRemoveExtraSpacing != removeExtraSpacing ||
            _cachedPaginationTextAlign != textAlignEnum) {
          // Repaginated (font size, rotation) on the end page: the page count
          // changes under it, so it moves to the new end page, where the
          // reader was, rather than onto a page of text it never turned to.
          if (cachedPagination != null && atChapterEnd.value) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !spreadController.hasClients) return;
              final pages = cachedPagination;
              if (pages == null) return;
              final endPage = isDouble ? pages.spreadCount : pages.pageCount;
              // The end page leaves currentSpreadIndex alone, so it is moved
              // to the new last page here: the old index would save a lower
              // progress on leaving, and unmark a chapter read to its end.
              currentSpreadIndex = endPage > 0 ? endPage - 1 : 0;
              spreadController.jumpToPage(endPage);
            });
          }
          cachedPagination = NovelPaginator.paginate(
            htmlContent: htmlData,
            pageWidth: singlePageWidth,
            pageHeight: pageHeight,
            fontSize: fontSize.toDouble(),
            lineHeight: lineHeight,
            padding: padding.toDouble(),
            fontFamily: fontFamily,
            removeExtraSpacing: removeExtraSpacing,
            textAlign: textAlignEnum,
          );
          _cachedPaginationWidth = singlePageWidth;
          _cachedPaginationHeight = pageHeight;
          _cachedPaginationFontSize = fontSize;
          _cachedPaginationLineHeight = lineHeight;
          _cachedPaginationPadding = padding;
          _cachedPaginationHtml = htmlData;
          _cachedPaginationFontFamily = fontFamily;
          _cachedPaginationRemoveExtraSpacing = removeExtraSpacing;
          _cachedPaginationTextAlign = textAlignEnum;
        }

        if (!scrollRestoreScheduled) {
          scrollRestoreScheduled = true;
          final progress = double.tryParse(chapter.lastPageRead ?? '') ?? 0.0;
          final targetIndex = isDouble
              ? cachedPagination!.spreadForProgress(progress)
              : cachedPagination!.pageForProgress(progress);
          currentSpreadIndex = targetIndex;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (spreadController.hasClients) {
              spreadController.jumpToPage(targetIndex);
              scrolled = true;
            }
          });
        }

        final pagination = cachedPagination!;
        final totalCount = isDouble
            ? pagination.spreadCount
            : pagination.pageCount;

        return Container(
          color: parsedBackgroundColor,
          child: PageView.builder(
            controller: spreadController,
            // One more: the empty end page the next chapter pill stands on.
            itemCount: totalCount + 1,
            onPageChanged: (index) {
              final (:atEnd, page: pageIndex) = chapterEndPage(
                index,
                totalCount,
              );
              atChapterEnd.value = atEnd;
              // The progress, the slider and the saved position stay on the
              // last real page. Turning onto the end page reads the chapter
              // to its end, which a chapter of one page or spread (progress
              // 0) never reaches otherwise.
              if (atEnd) {
                readerController.setChapterOffset(1, 1, true);
                return;
              }
              currentSpreadIndex = pageIndex;
              final progress = isDouble
                  ? pagination.progressForSpread(pageIndex)
                  : pagination.progressForPage(pageIndex);
              offset = progress * (maxOffset > 0 ? maxOffset : 100);
              maxOffset = (maxOffset > 0 ? maxOffset : 100);
              readerController.setChapterOffset(offset, maxOffset, true);
              rebuildDetail.add(offset);
            },
            itemBuilder: (context, index) {
              // The page colour comes from the container behind.
              if (index >= totalCount) return const SizedBox.expand();
              if (isDouble) {
                final leftHtml = pagination.leftPageForSpread(index);
                final rightHtml = pagination.rightPageForSpread(index);

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ClipRect(
                        child: SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: NovelHtmlContent(
                            htmlData: leftHtml,
                            fontFamily: fontFamily,
                            fontSize: fontSize,
                            lineHeight: lineHeight,
                            padding: padding,
                            textAlign: textAlignEnum,
                            removeExtraSpacing: removeExtraSpacing,
                            textColor: parsedTextColor,
                            backgroundColor: parsedBackgroundColor,
                            showTts: showTts,
                            tts: tts,
                            epubBook: epubBook,
                          ),
                        ),
                      ),
                    ),
                    VerticalDivider(
                      width: 1,
                      thickness: 0.5,
                      color: context.shiori.color.hairline,
                    ),
                    Expanded(
                      child: rightHtml != null
                          ? ClipRect(
                              child: SingleChildScrollView(
                                physics: const NeverScrollableScrollPhysics(),
                                child: NovelHtmlContent(
                                  htmlData: rightHtml,
                                  fontFamily: fontFamily,
                                  fontSize: fontSize,
                                  lineHeight: lineHeight,
                                  padding: padding,
                                  textAlign: textAlignEnum,
                                  removeExtraSpacing: removeExtraSpacing,
                                  textColor: parsedTextColor,
                                  backgroundColor: parsedBackgroundColor,
                                  showTts: showTts,
                                  tts: tts,
                                  epubBook: epubBook,
                                ),
                              ),
                            )
                          : Container(color: parsedBackgroundColor),
                    ),
                  ],
                );
              } else {
                final pageHtml = pagination.pageForIndex(index);
                return ClipRect(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: NovelHtmlContent(
                      htmlData: pageHtml,
                      fontFamily: fontFamily,
                      fontSize: fontSize,
                      lineHeight: lineHeight,
                      padding: padding,
                      textAlign: textAlignEnum,
                      removeExtraSpacing: removeExtraSpacing,
                      textColor: parsedTextColor,
                      backgroundColor: parsedBackgroundColor,
                      showTts: showTts,
                      tts: tts,
                      epubBook: epubBook,
                    ),
                  ),
                );
              }
            },
          ),
        );
      },
    );
  }
}
