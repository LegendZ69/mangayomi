import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/manga/reader/mixins/reader_input_and_mode_mixin.dart';
import 'package:mangayomi/modules/manga/reader/mixins/reader_prefetch_mixin.dart';
import 'package:mangayomi/modules/reader_common/mixins/reader_auto_scroll.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// Keeps a chapter opened at its saved page in a continuous mode on that
/// page while the pages around it load and change size, until the reader
/// moves on from it: a drag or a wheel, a page turned by a key, a tap or a
/// volume button, the slider, another mode, auto-scroll.
mixin ReaderContinuousRestore<T extends ConsumerStatefulWidget>
    on ReaderPrefetchMixin<T>, ReaderInputAndModeMixin<T>, ReaderAutoScroll<T> {
  ListController get restoreListController;

  /// Whether the saved page is still being restored, at
  /// [initialContinuousTargetIndex] in the list.
  bool initialContinuousJumpPending = false;
  int? initialContinuousTargetIndex;

  void endContinuousRestore() {
    initialContinuousJumpPending = false;
    initialContinuousTargetIndex = null;
  }

  /// A wheel or a drag: only the reader scrolls the list that way.
  void onContinuousRestoreScroll(ScrollNotification notification) {
    if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      endContinuousRestore();
    }
  }

  @override
  void handlePageNavigation({required bool forward}) {
    endContinuousRestore();
    super.handlePageNavigation(forward: forward);
  }

  @override
  void startAutoScroll() {
    endContinuousRestore();
    super.startAutoScroll();
  }

  /// A split before the saved page moves it down the list.
  @override
  void didSplitPage(int index, int added) {
    super.didSplitPage(index, added);
    final target = initialContinuousTargetIndex;
    if (target != null && index < target) {
      initialContinuousTargetIndex = target + added;
    }
  }

  /// A page loaded at its size, which moved the ones after it: back to the
  /// saved page.
  void onContinuousPageImageLoaded(int index) {
    if (!initialContinuousJumpPending ||
        !cachedReaderMode.isContinuous ||
        initialContinuousTargetIndex == null) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !initialContinuousJumpPending) return;
      final targetIndex = initialContinuousTargetIndex;
      if (targetIndex == null ||
          !restoreListController.isAttached ||
          !inputContinuousScrollController.hasClients) {
        return;
      }
      restoreListController.jumpToItem(
        index: targetIndex,
        scrollController: inputContinuousScrollController,
        alignment: 0.0,
      );
    });
  }
}
