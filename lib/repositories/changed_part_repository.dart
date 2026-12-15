import 'dart:convert';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/sync_preference_repository.dart';

// The sync engine's local outbox: one row per pending change to push on the
// next sync. [writeTxn] on the write methods below mirrors the original
// call sites - false means the caller already has a write transaction open
// (e.g. inside another repository's queued transaction) and this must NOT
// open or queue one of its own, since Isar only allows one at a time.
class ChangedPartRepository {
  List<ChangedPart> getAll() =>
      isar.changedParts.filter().idIsNotNull().findAllSync();

  List<ChangedPart> getByActions(List<ActionType> actionTypes) {
    var query = isar.changedParts
        .filter()
        .idIsNotNull()
        .and()
        .actionTypeEqualTo(actionTypes.first);
    for (final at in actionTypes.skip(1)) {
      query = query.or().actionTypeEqualTo(at);
    }
    return query.findAllSync();
  }

  void recordIfSyncOn(
    ActionType action,
    int? isarId,
    Object data,
    bool writeTxn, {
    int? clientId,
    int syncId = 1,
  }) {
    if (!(syncPreferenceRepository.getById(syncId)?.syncOn ?? false)) return;
    add(action, isarId, data, writeTxn, clientId: clientId);
  }

  void add(
    ActionType action,
    int? isarId,
    Object data,
    bool writeTxn, {
    int? clientId,
  }) {
    final changedPart = isar.changedParts
        .filter()
        .actionTypeEqualTo(action)
        .isarIdEqualTo(isarId)
        .findFirstSync();
    void putChangedPart() {
      if (changedPart != null) {
        isar.changedParts.putSync(
          changedPart
            ..clientId = clientId ?? changedPart.clientId
            ..data = jsonEncode(data)
            ..clientDate = DateTime.now().millisecondsSinceEpoch,
        );
      } else {
        isar.changedParts.putSync(
          ChangedPart(
            actionType: action,
            isarId: isarId,
            clientId: clientId,
            data: jsonEncode(data),
            clientDate: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    }

    if (writeTxn) {
      dbWriteQueue.run(() => isar.writeTxnSync(putChangedPart));
    } else {
      putChangedPart();
    }
  }

  Future<void> addAsync(
    ActionType action,
    int? isarId,
    Object data,
    bool writeTxn, {
    int? clientId,
  }) async {
    final changedPart = isar.changedParts
        .filter()
        .actionTypeEqualTo(action)
        .isarIdEqualTo(isarId)
        .findFirstSync();
    Future<void> putChangedPart() async {
      if (changedPart != null) {
        await isar.changedParts.put(
          changedPart
            ..clientId = clientId ?? changedPart.clientId
            ..data = jsonEncode(data)
            ..clientDate = DateTime.now().millisecondsSinceEpoch,
        );
      } else {
        await isar.changedParts.put(
          ChangedPart(
            actionType: action,
            isarId: isarId,
            clientId: clientId,
            data: jsonEncode(data),
            clientDate: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    }

    if (writeTxn) {
      await dbWriteQueue.run(() => isar.writeTxn(putChangedPart));
    } else {
      await putChangedPart();
    }
  }

  Future<void> clear(List<ActionType> actions, bool txn) async {
    var temp = isar.changedParts.filter().actionTypeEqualTo(actions.first);
    for (ActionType action in actions.skip(1)) {
      temp = temp.or().actionTypeEqualTo(action);
    }
    final ids = await temp.idProperty().findAll();
    if (txn) {
      await dbWriteQueue.run(
        () => isar.writeTxn(() => isar.changedParts.deleteAll(ids)),
      );
    } else {
      await isar.changedParts.deleteAll(ids);
    }
  }

  /// Deletes [sent], the entries a sync read and uploaded, from the outbox.
  /// The sync takes a while: an entry recorded meanwhile has not been sent
  /// and is kept, as is one recorded again (add() refreshes it in place).
  Future<void> clearSent(List<ChangedPart> sent) => dbWriteQueue.run(
    () => isar.writeTxn(() async {
      final current = await isar.changedParts.getAll([
        for (final part in sent) part.id!,
      ]);
      await isar.changedParts.deleteAll([
        for (var i = 0; i < sent.length; i++)
          if (current[i] case final part?
              when part.clientDate == sent[i].clientDate &&
                  part.clientId == sent[i].clientId &&
                  part.data == sent[i].data)
            part.id!,
      ]);
    }),
  );

  void clearAll(bool txn) {
    if (txn) {
      dbWriteQueue.run(
        () => isar.writeTxnSync(() => isar.changedParts.clearSync()),
      );
    } else {
      isar.changedParts.clearSync();
    }
  }

  Future<void> backfillMissingClientIds(int Function() generateId) async {
    if (isar.categorys.where().clientIdIsNull().isEmptySync() &&
        isar.mangas.where().clientIdIsNull().isEmptySync() &&
        isar.chapters.where().clientIdIsNull().isEmptySync() &&
        isar.tracks.where().clientIdIsNull().isEmptySync() &&
        isar.historys.where().clientIdIsNull().isEmptySync() &&
        isar.updates.where().clientIdIsNull().isEmptySync()) {
      return;
    }

    // Read again in the transaction: a write queued before this one, a
    // refresh or the reader, would otherwise be put back as it was.
    await dbWriteQueue.run(() {
      isar.writeTxnSync(() {
        for (final row
            in isar.categorys.where().clientIdIsNull().findAllSync()) {
          isar.categorys.putSync(row..clientId = generateId());
        }
        for (final row in isar.mangas.where().clientIdIsNull().findAllSync()) {
          isar.mangas.putSync(row..clientId = generateId());
        }
        for (final row
            in isar.chapters.where().clientIdIsNull().findAllSync()) {
          isar.chapters.putSync(row..clientId = generateId());
        }
        for (final row in isar.tracks.where().clientIdIsNull().findAllSync()) {
          isar.tracks.putSync(row..clientId = generateId());
        }
        for (final row
            in isar.historys.where().clientIdIsNull().findAllSync()) {
          isar.historys.putSync(row..clientId = generateId());
        }
        for (final row in isar.updates.where().clientIdIsNull().findAllSync()) {
          isar.updates.putSync(row..clientId = generateId());
        }
      });
    });
  }
}

final changedPartRepository = ChangedPartRepository();
