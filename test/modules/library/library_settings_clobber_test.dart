import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/modules/library/widgets/continue_shelf.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

/// The library's filter, sort and display notifiers are keyed by a Settings
/// object: the row as it was when the screen or the sheet using them was
/// built. Each must change its own field on the row as it is now, not write
/// that copy back over whatever was saved since. Same pattern as
/// test/settings/settings_clobber_test.dart.
void main() {
  late Directory directory;
  late ProviderContainer container;

  /// The row as a sheet opened now would hold it.
  late Settings held;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('library_clobber');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'library_clobber_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()));
    container = ProviderContainer();
    held = settingsRepository.current;
  });

  tearDown(() async {
    container.dispose();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Settings stored() => isar.settings.getSync(227)!;

  /// The writes are queued without being awaited; a trailing no-op queued
  /// after them flushes the queue.
  Future<void> flush() => settingsRepository.transaction(() {});

  /// Something saved after [held] was read: by a control that reads the row
  /// afresh, as the grid size slider and the Continue row switch do.
  Future<void> saveSince() async {
    container
        .read(libraryGridSizeStateProvider(itemType: ItemType.manga).notifier)
        .set(5, end: true);
    container.read(continueShelfProvider.notifier).set(false);
    await flush();
    expect(stored().mangaGridSize, 5);
    expect(stored().showContinueShelf, isFalse);
  }

  void expectKept() {
    expect(stored().mangaGridSize, 5, reason: 'grid size written over');
    expect(stored().showContinueShelf, isFalse, reason: 'shelf written over');
  }

  test(
    'a display switch keeps what was saved since its row was read',
    () async {
      await saveSince();

      container
          .read(
            libraryLanguageStateProvider(
              itemType: ItemType.manga,
              settings: held,
            ).notifier,
          )
          .set(true);
      await flush();

      expect(stored().libraryShowLanguage, isTrue);
      // The copy the notifier holds follows, for whoever reads it next.
      expect(held.libraryShowLanguage, isTrue);
      expectKept();
    },
  );

  test('the display mode keeps what was saved since', () async {
    await saveSince();

    container
        .read(
          libraryDisplayTypeStateProvider(
            itemType: ItemType.manga,
            settings: held,
          ).notifier,
        )
        .setLibraryDisplayType(DisplayType.list);
    await flush();

    expect(stored().displayType, DisplayType.list);
    expectKept();
  });

  test('a filter keeps what was saved since', () async {
    await saveSince();

    final filter = mangaFilterUnreadStateProvider(
      itemType: ItemType.manga,
      mangaList: const [],
      settings: held,
    );
    container.listen(filter, (_, _) {});
    container.read(filter.notifier).update();
    await flush();

    expect(stored().libraryFilterMangasUnreadType, 1);
    expect(container.read(filter), 1);
    expectKept();
  });

  test('the extension filter keeps what was saved since', () async {
    await saveSince();

    container
        .read(
          mangaFilterSourceStateProvider(
            itemType: ItemType.manga,
            mangaList: const [],
            settings: held,
          ).notifier,
        )
        .set(['Alpha']);
    await flush();

    expect(stored().libraryFilterMangasSourceIds, ['Alpha']);
    expectKept();
  });

  test('the sort keeps what was saved since', () async {
    await saveSince();

    final sort = sortLibraryMangaStateProvider(
      itemType: ItemType.manga,
      settings: held,
    );
    container.listen(sort, (_, _) {});
    container.read(sort.notifier).set(3);
    await flush();

    expect(stored().sortLibraryManga?.index, 3);
    expect(container.read(sort).index, 3);
    expectKept();
  });

  test('each item type has its own field', () async {
    container
        .read(
          libraryShowCategoryTabsStateProvider(
            itemType: ItemType.anime,
            settings: held,
          ).notifier,
        )
        .set(true);
    container
        .read(
          libraryLocalSourceStateProvider(
            itemType: ItemType.novel,
            settings: held,
          ).notifier,
        )
        .set(true);
    await flush();

    expect(stored().animeLibraryShowCategoryTabs, isTrue);
    expect(stored().novelLibraryLocalSource, isTrue);
    expect(stored().libraryShowCategoryTabs, isNot(true));
    expect(stored().libraryLocalSource, isNot(true));
  });
}
