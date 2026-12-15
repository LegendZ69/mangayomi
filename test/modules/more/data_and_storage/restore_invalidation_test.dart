import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/changed.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/modules/main_view/nav_groups.dart';
import 'package:mangayomi/modules/main_view/providers/tv_mode_provider.dart';
import 'package:mangayomi/modules/more/data_and_storage/providers/restore_invalidation.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/router/router.dart';

/// Stands in for the router, which a unit test has none of.
class _Location extends RouterCurrentLocationState {
  @override
  String? build() => '/MangaLibrary';

  @override
  void refresh() {}
}

/// Gives the test a Ref to call the restore's invalidation with.
class _Restore extends Notifier<void> {
  @override
  void build() {}

  void finish() => invalidateCommonRestoreState(ref);
}

final _restoreProvider = NotifierProvider<_Restore, void>(_Restore.new);

/// After a restore the navigation is laid out as the restored settings say,
/// not as it was before (a backup made with grouping off restored from the
/// first run stayed grouped until a restart).
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400; step out of it for the
    // one download Isar needs.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('restore_invalidation');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema, SyncPreferenceSchema, ChangedPartSchema],
      directory: directory.path,
      name: 'restore_invalidation_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()));
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('the navigation layout is read again after a restore', () {
    final container = ProviderContainer(
      overrides: [
        routerCurrentLocationStateProvider.overrideWith(_Location.new),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(navGroupingProvider), isTrue);
    expect(container.read(mergeLibraryNavMobileStateProvider), isFalse);
    expect(container.read(tvPlayerStyleProvider), isTrue);
    expect(container.read(tvHomeGenreRowsProvider), isTrue);
    final animeOnly = container.read(animeOnlyTvModeProvider);
    final homeStyle = container.read(tvHomeStyleProvider);

    // What the restore wrote over the row.
    isar.writeTxnSync(
      () => isar.settings.putSync(
        isar.settings.getSync(227)!
          ..groupNavDestinations = false
          ..mergeLibraryNavMobile = true
          ..tvAnimeOnlyOverride = !animeOnly
          ..tvPlayerStyle = false
          ..tvHomeStyle = !homeStyle
          ..tvHomeGenreRows = false,
      ),
    );
    container.read(_restoreProvider.notifier).finish();

    expect(container.read(navGroupingProvider), isFalse);
    expect(container.read(mergeLibraryNavMobileStateProvider), isTrue);
    expect(container.read(animeOnlyTvModeProvider), !animeOnly);
    expect(container.read(tvPlayerStyleProvider), isFalse);
    expect(container.read(tvHomeStyleProvider), !homeStyle);
    expect(container.read(tvHomeGenreRowsProvider), isFalse);
  });
}
