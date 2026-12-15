import 'dart:async';

import 'package:isar_community/isar.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/models/category.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

class CategoryRepository {
  Category? findById(int id) => isar.categorys.getSync(id);

  Stream<List<Category>> watchAll() =>
      isar.categorys.where().watch(fireImmediately: true);

  List<Category> getAll() =>
      isar.categorys.filter().idIsNotNull().findAllSync();

  List<Category> getChangedSince(int since) => isar.categorys
      .filter()
      .updatedAtGreaterThan(since, include: true)
      .findAllSync();

  // Indexed, as in ChapterRepository.getByClientId.
  Category? getByClientId(int clientId) =>
      isar.categorys.where().clientIdEqualTo(clientId).findFirstSync() ??
      isar.categorys.getSync(clientId);

  // Async twin, for callers already inside an async writeTxn/writeTransactionAsync
  // — Isar rejects a sync findAllSync() call from inside an async transaction.
  Future<List<Category>> getAllAsync() =>
      isar.categorys.filter().idIsNotNull().findAll();

  bool isNotEmptyByItemType(ItemType itemType) => isar.categorys
      .filter()
      .idIsNotNull()
      .and()
      .forItemTypeEqualTo(itemType)
      .isNotEmptySync();

  List<Category> getByItemType(ItemType itemType) =>
      isar.categorys.filter().forItemTypeEqualTo(itemType).findAllSync();

  Stream<List<Category>> watchByItemTypeSimple(ItemType itemType) => isar
      .categorys
      .filter()
      .forItemTypeEqualTo(itemType)
      .watch(fireImmediately: true);

  Stream<List<Category>> watchByItemType(ItemType itemType) => isar.categorys
      .filter()
      .idIsNotNull()
      .and()
      .forItemTypeEqualTo(itemType)
      .watch(fireImmediately: true);

  // Stamped like save(): a category hidden on the TV is hidden everywhere.
  Future<void> setHidden(Category category, bool hidden) =>
      dbWriteQueue.run(() {
        isar.writeTxnSync(
          () => isar.categorys.putSync(
            category
              ..hide = hidden
              ..updatedAt = DateTime.now().millisecondsSinceEpoch,
          ),
        );
      });

  // Stamps updatedAt for callers that just want to persist a mutated Category
  // they already hold, without setting the timestamp themselves.
  Future<void> save(Category category) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      category.updatedAt = DateTime.now().millisecondsSinceEpoch;
      isar.categorys.putSync(category);
    });
  });

  Future<void> putAll(List<Category> categories) => dbWriteQueue.run(
    () => isar.writeTxn(() => isar.categorys.putAll(categories)),
  );

  // Uncategorizes every manga that had this category, then deletes it. The
  // series are stamped: what they are in changed, and is synced with them.
  Future<void> remove(Category category) => dbWriteQueue.run(
    () => isar.writeTxnSync(
      () => removeSync(
        category.id!,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ),
  );

  Future<void> create(Category category) => dbWriteQueue.run(() {
    isar.writeTxnSync(() {
      isar.categorys.putSync(category..pos = category.id);
      final nulls = isar.categorys.filter().posIsNull().findAllSync();
      for (final c in nulls) {
        c.pos = c.id;
      }
      if (nulls.isNotEmpty) {
        isar.categorys.putAllSync(nulls);
      }
    });
  });

  // Sync/async primitives below are for callers already inside a write
  // transaction opened by transaction()/writeTransaction() — they don't
  // queue on their own.
  Future<int> putAsync(Category category) => isar.categorys.put(category);

  Future<bool> deleteAsync(int id) => isar.categorys.delete(id);

  int putSync(Category category) => isar.categorys.putSync(category);

  void deleteSync(int id) => isar.categorys.deleteSync(id);

  // Takes category [id] out of every series in it, then deletes it. A
  // category deleted on another device comes through here too: its id left
  // on a series put that series in no tab, or in a later category given the
  // same id. [updatedAt] stamps the series, for a change made on this device.
  void removeSync(int id, {int? updatedAt}) {
    final items = isar.mangas
        .filter()
        .categoriesElementEqualTo(id)
        .findAllSync();
    for (final manga in items) {
      manga.categories = List<int>.from(manga.categories ?? [])..remove(id);
      if (updatedAt != null) manga.updatedAt = updatedAt;
    }
    isar.mangas.putAllSync(items);
    isar.categorys.deleteSync(id);
  }

  void putAllSync(List<Category> categories) =>
      isar.categorys.putAllSync(categories);

  void clearSync() => isar.categorys.clearSync();

  // Escape hatch for category-rooted transactions too specific to name.
  Future<T> transaction<T>(FutureOr<T> Function() body) =>
      dbWriteQueue.run(body);

  Future<T> writeTransaction<T>(T Function() body) =>
      dbWriteQueue.run(() => isar.writeTxnSync(body));

  Future<T> writeTransactionAsync<T>(Future<T> Function() body) =>
      dbWriteQueue.run(() => isar.writeTxn(body));
}

final categoryRepository = CategoryRepository();
