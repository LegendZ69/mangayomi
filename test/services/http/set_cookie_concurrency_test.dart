import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/services/http/m_client.dart';

/// Cookie saves are queued settings writes. Two of them in flight at once (a
/// Cloudflare resolve and a webview login, or the Quark/UC extractor's two
/// unawaited calls) must both survive.
void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400; step out of it for the
    // Isar core download, as settings_clobber_test does.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('set_cookie_concurrency');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'cookies_${directory.path.hashCode}',
    );
    isar.writeTxnSync(
      () => isar.settings.putSync(
        Settings()..cookiesList = [MCookie(host: 'old.example', cookie: 'k=0')],
      ),
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  List<String?> storedHosts() => [
    for (final cookie in isar.settings.getSync(227)!.cookiesList ?? <MCookie>[])
      cookie.host,
  ];

  test('two saves started together keep both hosts', () async {
    await Future.wait([
      MClient.setCookie('https://a.example', '', null, cookie: 'x=1'),
      MClient.setCookie('https://b.example', '', null, cookie: 'y=2'),
    ]);

    expect(
      storedHosts(),
      unorderedEquals(['old.example', 'a.example', 'b.example']),
    );
  });

  test('a delete started with a save keeps the saved host', () async {
    await Future.wait([
      MClient.setCookie('https://a.example', '', null, cookie: 'x=1'),
      MClient.deleteAllCookies('https://old.example'),
    ]);

    expect(storedHosts(), ['a.example']);
  });
}
