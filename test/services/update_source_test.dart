import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/extension_update.dart';
import 'package:mangayomi/services/fetch_sources_list.dart';

/// Installing or updating a Mihon extension saves the download as its code
/// and asks the extension server for its headers, filters and settings.
void main() {
  late Directory directory;
  late HttpServer server;
  late String base;

  // What the download answers, and whether the extension server is up.
  var apkStatus = 200;
  List<int> apk = [0x50, 0x4B, 0x03, 0x04, 1, 2, 3];
  var serverUp = true;

  final repo = Repo(name: 'Origin', jsonUrl: 'https://origin.test/index.json');

  Source installed() =>
      Source(id: 7, name: 'Mihon', lang: 'en', version: '1.0.0')
        ..isAdded = true
        ..isLocal = false
        ..isActive = true
        ..sourceCode = 'GOOD'
        ..headers = '{"Referer":"https://example.test/"}'
        ..filterList = '{"filters":[]}'
        ..itemType = ItemType.manga
        ..sourceCodeLanguage = SourceCodeLanguage.mihon
        ..repo = repo;

  Source listing() => Source(id: 7, name: 'Mihon', lang: 'en', version: '1.1.0')
    ..sourceCodeUrl = '$base/ext.apk'
    ..itemType = ItemType.manga
    ..sourceCodeLanguage = SourceCodeLanguage.mihon;

  Source stored() => isar.sources.getSync(7)!;

  // A port nothing listens on, as after a launch that moved the server.
  late String deadServer;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    apkStatus = 200;
    apk = [0x50, 0x4B, 0x03, 0x04, 1, 2, 3];
    serverUp = true;
    directory = Directory.systemTemp.createTempSync('update_source');
    isar = await Isar.open(
      [SourceSchema, SettingsSchema],
      directory: directory.path,
      name: 'update_source_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.sources.putSync(installed()));
    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    deadServer = 'http://127.0.0.1:${dead.port}';
    await dead.close();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/ext.apk') {
        response.statusCode = apkStatus;
        response.add(apk);
      } else if (request.uri.path == '/dalvik') {
        final method = jsonDecode(
          await utf8.decoder.bind(request).join(),
        )['method'];
        response.write(switch (method) {
          'headersManga' => '["Referer","https://example.test/"]',
          'supportLatestManga' => 'true',
          // The defaults: the server is not told what was chosen.
          'preferencesManga' => jsonEncode([
            {
              'key': 'rating',
              'listPreference': {
                'title': 'Content rating',
                'valueIndex': 0,
                'entries': ['Safe', 'Suggestive', 'Erotica', 'All'],
                'entryValues': ['safe', 'suggestive', 'erotica', 'all'],
              },
            },
            {
              'key': 'covers',
              'switchPreferenceCompat': {'title': 'Covers', 'value': true},
            },
          ]),
          _ => '[]',
        });
      }
      await response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dbWriteQueue.run(() async {});
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<void> update() => updateSource(
    listing(),
    serverUp ? base : deadServer,
    repo,
    ItemType.manga,
  );

  test('an error page is not installed as the extension', () async {
    apkStatus = 404;
    // A network failure, not one to file against the app.
    await expectLater(update(), throwsA(predicate(isExpectedFailure)));
    expect(stored().sourceCode, 'GOOD');
    expect(stored().version, '1.0.0');
  });

  test('nor a page answered 200 that is not an APK', () async {
    apk = utf8.encode('<html>Sign in to the network</html>');
    await expectLater(update(), throwsA(isA<HttpException>()));
    expect(stored().sourceCode, 'GOOD');
  });

  test('with the extension server down, nothing is saved', () async {
    serverUp = false;
    await expectLater(update(), throwsA(predicate(isExpectedFailure)));
    expect(stored().version, '1.0.0');
    expect(stored().headers, '{"Referer":"https://example.test/"}');
    expect(stored().filterList, '{"filters":[]}');
  });

  test('an update keeps a source that was switched off, off', () async {
    isar.writeTxnSync(
      () => isar.sources.putSync(installed()..isActive = false),
    );
    await update();
    expect(stored().version, '1.1.0');
    expect(stored().supportLatest, true);
    expect(stored().isActive, false);
  });

  test('an update keeps the settings chosen (#1165)', () async {
    isar.writeTxnSync(
      () => isar.sources.putSync(
        installed()
          ..preferenceList = jsonEncode([
            {
              'key': 'rating',
              'listPreference': {
                'title': 'Content rating',
                'valueIndex': 2,
                'entries': ['Safe', 'Suggestive', 'All'],
                'entryValues': ['safe', 'suggestive', 'all'],
              },
            },
            {
              'key': 'covers',
              'switchPreferenceCompat': {'title': 'Covers', 'value': false},
            },
          ]),
      ),
    );
    await update();
    final prefs = (jsonDecode(stored().preferenceList!) as List)
        .map((e) => SourcePreference.fromJson(e))
        .toList();
    final rating = prefs.firstWhere((p) => p.key == 'rating').listPreference!;
    // The new build's options, with the same value chosen at its new place.
    expect(rating.entries, ['Safe', 'Suggestive', 'Erotica', 'All']);
    expect(rating.entryValues![rating.valueIndex!], 'all');
    final covers = prefs.firstWhere((p) => p.key == 'covers');
    expect(covers.switchPreferenceCompat!.value, false);
  });

  test('an install after uninstalling starts from the defaults', () async {
    // Uninstalling wipes the settings, not the list on the row.
    isar.writeTxnSync(
      () => isar.sources.putSync(
        installed()
          ..isAdded = false
          ..sourceCode = ''
          ..preferenceList = jsonEncode([
            {
              'key': 'rating',
              'listPreference': {
                'title': 'Content rating',
                'valueIndex': 2,
                'entries': ['Safe', 'Suggestive', 'All'],
                'entryValues': ['safe', 'suggestive', 'all'],
              },
            },
          ]),
      ),
    );
    await update();
    final rating = (jsonDecode(stored().preferenceList!) as List)
        .map((e) => SourcePreference.fromJson(e))
        .firstWhere((p) => p.key == 'rating')
        .listPreference!;
    expect(rating.entryValues![rating.valueIndex!], 'safe');
  });

  test('a failed automatic update is offered instead', () async {
    apkStatus = 503;
    await applyExtensionUpdates(
      offers: {
        7: [ExtensionOffer(repo, listing())],
      },
      readRepos: {repo.jsonUrl!},
      autoUpdate: true,
      androidProxyServer: base,
      itemType: ItemType.manga,
    );
    expect(stored().version, '1.0.0');
    expect(stored().sourceCode, 'GOOD');
    expect(stored().versionLast, '1.1.0');
  });

  test('detects corrupted packaged extensions (HTML 404 saved as APK)', () {
    final validApk = Source(id: 1, name: 'Valid', lang: 'en')
      ..sourceCodeLanguage = SourceCodeLanguage.mihon
      ..sourceCode = base64.encode(apk);
    final html404 = Source(id: 2, name: 'Comic Days', lang: 'ja')
      ..sourceCodeLanguage = SourceCodeLanguage.mihon
      ..sourceCode = base64.encode(utf8.encode('\n\n<!DOCTYPE html><html>404'));
    final jsExt = Source(id: 3, name: 'JS', lang: 'en')
      ..sourceCodeLanguage = SourceCodeLanguage.javascript
      ..sourceCode = 'class DefaultExtension {}';

    expect(isCorruptedPackageCode(validApk), isFalse);
    expect(hasValidExtensionCode(validApk), isTrue);
    expect(isCorruptedPackageCode(html404), isTrue);
    expect(hasValidExtensionCode(html404), isFalse);
    expect(isCorruptedPackageCode(jsExt), isFalse);
    expect(hasValidExtensionCode(jsExt), isTrue);
  });

  test(
    'applyExtensionUpdates automatically repairs a corrupted APK at the same version',
    () async {
      final htmlCode = base64.encode(
        utf8.encode('\n\n<!DOCTYPE html><html>Not Found</html>'),
      );
      isar.writeTxnSync(
        () => isar.sources.putSync(
          installed()
            ..version = '1.1.0'
            ..versionLast = '1.1.0'
            ..sourceCode = htmlCode,
        ),
      );

      await applyExtensionUpdates(
        offers: {
          7: [ExtensionOffer(repo, listing())],
        },
        readRepos: {repo.jsonUrl!},
        autoUpdate: false,
        androidProxyServer: base,
        itemType: ItemType.manga,
      );

      expect(stored().version, '1.1.0');
      expect(stored().sourceCode, base64.encode(apk));
      expect(hasValidExtensionCode(stored()), isTrue);
    },
  );
}
