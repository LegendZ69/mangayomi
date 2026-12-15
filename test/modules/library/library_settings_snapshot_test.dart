import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';

/// The library sheet hands every one of its controls the Settings object it
/// was opened with. A control stores its own field: what else changed in the
/// row since the sheet opened has to survive it.
void main() {
  late Directory directory;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400: step out of it for the
    // one download of the Isar core.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('library_snapshot');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'library_snapshot_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()..id = 227));
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Settings stored() => isar.settings.getSync(227)!;

  // The setters queue their write without awaiting it: wait on a no-op
  // queued after them.
  Future<void> flush() => settingsRepository.transaction(() {});

  /// Opens the sheet (takes its snapshot), then drags the grid size slider,
  /// which has always stored through a fresh read.
  Future<Settings> snapshotThenGridSize() async {
    final snapshot = stored();
    container
        .read(libraryGridSizeStateProvider(itemType: ItemType.manga).notifier)
        .set(5, end: true);
    await flush();
    expect(stored().mangaGridSize, 5);
    return snapshot;
  }

  test(
    'a display toggle keeps the grid size set after the sheet opened',
    () async {
      final snapshot = await snapshotThenGridSize();

      container
          .read(
            libraryShowCategoryTabsStateProvider(
              itemType: ItemType.manga,
              settings: snapshot,
            ).notifier,
          )
          .set(true);
      await flush();

      expect(stored().libraryShowCategoryTabs, isTrue);
      expect(stored().mangaGridSize, 5);
      // The snapshot follows, so a rebuilt control still reads its new value.
      expect(snapshot.libraryShowCategoryTabs, isTrue);
    },
  );

  test('a filter keeps the grid size set after the sheet opened', () async {
    final snapshot = await snapshotThenGridSize();

    final filter = mangaFilterStartedStateProvider(
      mangaList: const [],
      itemType: ItemType.manga,
      settings: snapshot,
    );
    container.read(filter.notifier).update();
    await flush();

    expect(container.read(filter), 1);
    expect(stored().libraryFilterMangasStartedType, 1);
    expect(stored().mangaGridSize, 5);
  });

  test('sort, display type and extension filter keep it too', () async {
    final snapshot = await snapshotThenGridSize();

    container
        .read(
          sortLibraryMangaStateProvider(
            itemType: ItemType.manga,
            settings: snapshot,
          ).notifier,
        )
        .set(4);
    container
        .read(
          libraryDisplayTypeStateProvider(
            itemType: ItemType.manga,
            settings: snapshot,
          ).notifier,
        )
        .setLibraryDisplayType(DisplayType.list);
    container
        .read(
          mangaFilterSourceStateProvider(
            mangaList: const [],
            itemType: ItemType.manga,
            settings: snapshot,
          ).notifier,
        )
        .set(['Alpha']);
    await flush();

    expect(stored().sortLibraryManga?.index, 4);
    expect(stored().displayType, DisplayType.list);
    expect(stored().libraryFilterMangasSourceIds, ['Alpha']);
    expect(stored().mangaGridSize, 5);
  });

  test('each media keeps its own field', () async {
    final snapshot = stored();

    container
        .read(
          libraryLanguageStateProvider(
            itemType: ItemType.anime,
            settings: snapshot,
          ).notifier,
        )
        .set(true);
    container
        .read(
          libraryShowNumbersOfItemsStateProvider(
            itemType: ItemType.novel,
            settings: snapshot,
          ).notifier,
        )
        .set(true);
    await flush();

    expect(stored().animeLibraryShowLanguage, isTrue);
    expect(stored().libraryShowLanguage, isNot(true));
    expect(stored().novelLibraryShowNumbersOfItems, isTrue);
    expect(stored().libraryShowNumbersOfItems, isNot(true));
  });
}
