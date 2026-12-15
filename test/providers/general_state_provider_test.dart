import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/providers/general_state_provider.dart';

/// MClient resolves through the custom DNS it holds, which it took at launch:
/// a server entered or cleared afterwards has to reach it too.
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
    directory = Directory.systemTemp.createTempSync('general_state');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'general_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()));
  });

  tearDown(() async {
    customDns = null;
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('a custom DNS server applies without a restart', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(customDnsStateProvider.notifier);

    notifier.set('9.9.9.9');
    expect(customDns, '9.9.9.9');

    notifier.set('');
    expect(customDns, '');
  });
}
