import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/providers/storage_provider.dart';

void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400, and the core's own
    // download is the one request that has to be real.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() => directory = Directory.systemTemp.createTempSync('init_db'));
  tearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('the database may outgrow Isar\'s 1 GiB where there is room', () {
    expect(
      databaseMaxSizeMiB(is64Bit: true, isIOS: false),
      greaterThan(Isar.defaultMaxSizeMiB),
    );
    // A map that does not fit in the address space keeps it from opening.
    expect(
      databaseMaxSizeMiB(is64Bit: false, isIOS: false),
      Isar.defaultMaxSizeMiB,
    );
    expect(
      databaseMaxSizeMiB(is64Bit: true, isIOS: true),
      Isar.defaultMaxSizeMiB,
    );
  });

  test('a new database gets its settings and the default button', () async {
    final db = await StorageProvider().initDB(directory.path);
    addTearDown(() => db.close(deleteFromDisk: true));

    expect(db.settings.getSync(227), isNotNull);
    expect(db.customButtons.where().findAllSync().single.title, '+85 s');
    // The larger limit is room to grow into, not space taken on disk.
    expect(
      File('${directory.path}/mangayomiDb.isar').lengthSync(),
      lessThan(64 * 1024 * 1024),
    );
  });

  test('deleting every custom button survives the next launch', () async {
    var db = await StorageProvider().initDB(directory.path);
    db.writeTxnSync(() => db.customButtons.clearSync());
    await db.close();

    db = await StorageProvider().initDB(directory.path);
    addTearDown(() => db.close(deleteFromDisk: true));

    expect(db.customButtons.countSync(), 0);
  });

  test(
    'a worker isolate opening the database leaves the trackers alone',
    () async {
      // As the launch leaves them once it has checked the tokens.
      var db = await StorageProvider().initDB(directory.path);
      db.writeTxnSync(
        () => db.trackPreferences.putSync(
          TrackPreference(syncId: 1, refreshing: false),
        ),
      );
      await db.close();

      db = await StorageProvider().initDB(directory.path, startupTasks: false);
      addTearDown(() => db.close(deleteFromDisk: true));

      expect(db.trackPreferences.getSync(1)!.refreshing, isFalse);
    },
  );

  test('a launch marks every logged-in tracker as refreshing', () async {
    var db = await StorageProvider().initDB(directory.path);
    db.writeTxnSync(
      () => db.trackPreferences.putSync(
        TrackPreference(syncId: 1, refreshing: false),
      ),
    );
    await db.close();

    db = await StorageProvider().initDB(directory.path);
    addTearDown(() => db.close(deleteFromDisk: true));

    expect(db.trackPreferences.getSync(1)!.refreshing, isTrue);
  });
}
