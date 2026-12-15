import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/novel/mixins/novel_pagination_tts_mixin.dart';
import 'package:mangayomi/modules/novel/novel_reader_controller_provider.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';
import 'package:mangayomi/modules/novel/utils/novel_paginator.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:material_ui/material_ui.dart';

/// The reader's side of the mixin, down to a scrolling page: what the tests
/// below drive is the mixin's own bookkeeping.
class _Host extends ConsumerStatefulWidget {
  const _Host();

  @override
  ConsumerState<_Host> createState() => _HostState();
}

class _HostState extends ConsumerState<_Host>
    with NovelPaginationAndTtsMixin<_Host> {
  @override
  Chapter get chapter => throw UnimplementedError();
  @override
  EpubNovel? get epubBook => null;
  @override
  NovelReaderController get readerController => throw UnimplementedError();
  @override
  final scrollController = ScrollController();
  @override
  final rebuildDetail = StreamController<double>.broadcast();
  @override
  double offset = 0;
  @override
  double maxOffset = 0;
  @override
  bool scrolled = false;
  @override
  bool scrollRestoreScheduled = false;

  final autoScroll = ValueNotifier(false);

  void sync(PageMode pageMode, ReaderMode readerMode) =>
      syncPaginationModeTransition(
        effectivePageMode: pageMode,
        readerMode: readerMode,
        autoScroll: autoScroll,
        stopAutoScroll: () {},
        startAutoScroll: () {},
      );

  @override
  void initState() {
    super.initState();
    initTtsSubscriptions();
  }

  @override
  void dispose() {
    disposePaginationAndTts();
    scrollController.dispose();
    rebuildDetail.close();
    autoScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView(
    controller: scrollController,
    children: const [SizedBox(height: 10000)],
  );
}

/// [count] pages of nothing in particular: only their number matters here.
NovelPaginationResult _pages(int count) => NovelPaginationResult(
  pages: List.filled(count, '<p>page</p>'),
  blockToPageMap: const {},
  totalBlocks: count,
);

Future<_HostState> _pump(WidgetTester tester) async {
  await tester.pumpWidget(
    const ProviderScope(child: MaterialApp(home: _Host())),
  );
  return tester.state<_HostState>(find.byType(_Host));
}

void main() {
  testWidgets('stopping TTS leaves the continuous page where it is', (
    tester,
  ) async {
    final host = await _pump(tester);
    // TTS has been reading this chapter: the blocks are counted.
    host.showTts = true;
    host.ttsTotalBlocks = 10;
    final end = host.scrollController.position.maxScrollExtent;
    host.scrollController.jumpTo(end);

    // What closing the TTS bar does, at the end of the chapter or on Stop.
    await NovelTtsService.instance.stop();
    await tester.pumpAndSettle();

    expect(
      host.scrollController.offset,
      end,
      reason: 'the rewind to paragraph 0 is no paragraph being read',
    );
    expect(host.ttsProgress.value.paragraph, -1);
  });

  testWidgets('the page mode is known from the first build', (tester) async {
    final host = await _pump(tester);

    host.sync(PageMode.doublePage, ReaderMode.ltr);

    expect(host.lastEffectivePageMode, PageMode.doublePage);
    expect(host.lastReaderMode, ReaderMode.ltr);
  });

  testWidgets('leaving on the last spread saves the end of the chapter', (
    tester,
  ) async {
    final host = await _pump(tester);
    host.sync(PageMode.doublePage, ReaderMode.ltr);
    host.cachedPagination = _pages(40);
    host.currentSpreadIndex = 19;

    host.updatePaginatedOffsetBeforeDispose(ReaderMode.ltr);

    // Spread 19 holds pages 39 and 40: read through the page mapping it
    // was page 19, about half, and the chapter was unmarked.
    expect(host.offset / host.maxOffset, greaterThanOrEqualTo(0.9));
  });

  testWidgets(
    'a page mode change while continuous keeps the scroll, not old pages',
    (tester) async {
      final host = await _pump(tester);
      // Paged first, on its first page, then continuous.
      host.sync(PageMode.onePage, ReaderMode.ltr);
      host.cachedPagination = _pages(40);
      host.currentSpreadIndex = 0;
      host.sync(PageMode.onePage, ReaderMode.verticalContinuous);
      await tester.pump();

      // Read on in the continuous page.
      final max = host.scrollController.position.maxScrollExtent;
      host.scrollController.jumpTo(max * 0.8);
      host.offset = max * 0.8;
      host.maxOffset = max;

      // A rotation with double page auto.
      host.sync(PageMode.doublePage, ReaderMode.verticalContinuous);
      await tester.pump();

      expect(host.scrollController.offset, closeTo(max * 0.8, 1));
    },
  );
}
