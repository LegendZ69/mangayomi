import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/history_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/update_repository.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'isar_providers.g.dart';

@riverpod
Stream<List<History>> getAllHistoryStream(
  Ref ref, {
  required ItemType itemType,
  String search = "",
}) async* {
  yield* historyRepository.watchByItemTypeAndSearch(itemType, search);
}

@Riverpod(keepAlive: true)
class ActiveHistoryItemTypeState extends _$ActiveHistoryItemTypeState {
  @override
  ItemType build() => ItemType.manga;

  void set(ItemType type) => state = type;
}

@riverpod
Stream<List<Update>> getAllUpdateStream(
  Ref ref, {
  required ItemType itemType,
  String search = "",
}) {
  // Filtering via .chapter((q) => q.manga(...)) makes Isar walk and fully
  // deserialize the linked Chapter+Manga for every Update row on every watch
  // re-evaluation. Resolving matching manga ids up front (indexed) and
  // filtering Updates by mangaId (also indexed) avoids that link traversal.
  final mangaIdsStream = mangaRepository.watchIdsByItemTypeAndSearch(
    itemType,
    search,
  );

  // Switch to a new updates watch whenever the id list changes. A
  // `yield*` here never returned (Isar watches don't end), so the list was
  // frozen at the first one and series added later never showed up.
  // Unrelated manga writes re-emit the same ids; those keep the watch.
  StreamSubscription<List<Update>>? updates;
  late final StreamSubscription<List<int>> ids;
  // Riverpod pauses the stream while nothing on screen listens (the tab is
  // kept mounted). The watches pause with it, as under the `yield*`, rather
  // than querying on every write and piling the results up here.
  final controller = StreamController<List<Update>>(
    onPause: () {
      ids.pause();
      updates?.pause();
    },
    onResume: () {
      ids.resume();
      updates?.resume();
    },
  );
  List<int>? currentIds;
  ids = mangaIdsStream.listen((mangaIds) {
    if (listEquals(mangaIds, currentIds)) return;
    currentIds = mangaIds;
    updates?.cancel();
    updates = updateRepository
        .watchByMangaIds(mangaIds)
        .listen(controller.add, onError: controller.addError);
  }, onError: controller.addError);
  ref.onDispose(() {
    ids.cancel();
    updates?.cancel();
    controller.close();
  });
  return controller.stream;
}
