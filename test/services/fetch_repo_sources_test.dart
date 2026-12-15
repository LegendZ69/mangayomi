import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/fetch_sources_list.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// A repository that could not be read is told apart from one that lists
/// nothing: only the second takes back the updates it offered.
void main() {
  late Directory directory;
  late HttpServer server;
  late String base;

  // What the repository index answers.
  var status = 200;
  var body = '[]';
  var indexHits = 0;
  final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 1, 2, 3];
  final servedApks = <String, List<int>>{};

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    await Isar.initializeIsarCore(download: true);
    PackageInfo.setMockInitialValues(
      appName: 'Mangayomi',
      packageName: 'com.kodjodevf.mangayomi',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  setUp(() async {
    status = 200;
    body = '[]';
    indexHits = 0;
    servedApks.clear();
    CrashReports.resetForTest();
    directory = Directory.systemTemp.createTempSync('fetch_repo_sources');
    isar = await Isar.open(
      [SourceSchema, SettingsSchema],
      directory: directory.path,
      name: 'fetch_repo_sources_${directory.path.hashCode}',
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final path = request.uri.path;
      if (path == '/index.min.json') {
        indexHits++;
        request.response
          ..statusCode = status
          ..write(body);
      } else if (path == '/dalvik') {
        final method = jsonDecode(
          await utf8.decoder.bind(request).join(),
        )['method'];
        request.response.write(switch (method) {
          'headersManga' => '[]',
          'supportLatestManga' => 'true',
          _ => '[]',
        });
      } else if (path == '/') {
        request.response
          ..statusCode = 200
          ..write('ok');
      } else if (servedApks.containsKey(path)) {
        request.response
          ..statusCode = 200
          ..add(servedApks[path]!);
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dbWriteQueue.run(() async {});
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Repo repo() => Repo(name: 'Origin', jsonUrl: '$base/index.min.json');

  Future<List<Source>> read() =>
      fetchRepoSources(repo: repo(), itemType: ItemType.manga);

  test('an empty index is read as listing nothing', () async {
    expect(await read(), isEmpty);
    expect(indexHits, 1, reason: 'not fetched a second time on empty list');
  });

  test('an index answering an error status was not read', () async {
    status = 503;
    body = 'Service Unavailable';
    await expectLater(read(), throwsA(anything));
    expect(indexHits, 1);
    expect(CrashReports.reports, isEmpty);
  });

  test('nor one answering a page that is not an index', () async {
    body = '<html><body>Just a moment...</body></html>';
    await expectLater(read(), throwsA(anything));
    expect(indexHits, 1);
    expect(CrashReports.reports, isEmpty);
  });

  test('nor one that cannot be reached', () async {
    await server.close(force: true);
    await expectLater(read(), throwsA(anything));
    expect(
      CrashReports.reports,
      isEmpty,
      reason: 'unreachable repos do not pollute Error reports',
    );
  });

  test('an unreachable repository keeps the update it offered', () async {
    final installed = Source(id: 7, name: 'Mihon', lang: 'en', version: '1.0.0')
      ..isAdded = true
      ..isLocal = false
      ..sourceCode = 'GOOD'
      ..versionLast = '1.1.0'
      ..itemType = ItemType.manga
      ..sourceCodeLanguage = SourceCodeLanguage.mihon
      ..repo = repo()
      ..updateRepo = repo();
    isar.writeTxnSync(() => isar.sources.putSync(installed));
    await server.close(force: true);

    await expectLater(
      installExtensionUpdate(
        installed: isar.sources.getSync(7)!,
        repos: [repo()],
        androidProxyServer: '',
        itemType: ItemType.manga,
      ),
      throwsA(anything),
    );
    final stored = isar.sources.getSync(7)!;
    expect(stored.versionLast, '1.1.0');
    expect(stored.updateRepo?.jsonUrl, repo().jsonUrl);
  });

  test('recordRepoSources refreshes stale URLs on uninstalled extensions and icons on installed ones', () async {
    final origin = repo();
    final uninstalled = Source(id: 10, name: 'Ext', lang: 'en', version: '1.0.0')
      ..isAdded = false
      ..isLocal = false
      ..sourceCodeUrl = '$base/apk/old-tag/ext-v1.0.0.apk'
      ..iconUrl = '$base/icon/old.png'
      ..itemType = ItemType.manga
      ..sourceCodeLanguage = SourceCodeLanguage.mihon
      ..repo = origin;
    final installed = Source(id: 11, name: 'Inst', lang: 'en', version: '1.0.0')
      ..isAdded = true
      ..isLocal = false
      ..sourceCode = 'GOOD'
      ..sourceCodeUrl = '$base/apk/old-tag/inst-v1.0.0.apk'
      ..iconUrl = '$base/icon/old-inst.png'
      ..itemType = ItemType.manga
      ..sourceCodeLanguage = SourceCodeLanguage.mihon
      ..repo = origin;
    isar.writeTxnSync(() => isar.sources.putAllSync([uninstalled, installed]));

    final latestUninstalled =
        Source(id: 10, name: 'Ext', lang: 'en', version: '1.2.0')
          ..sourceCodeUrl = '$base/apk/new-tag/ext-v1.2.0.apk'
          ..iconUrl = '$base/icon/new.png'
          ..itemType = ItemType.manga
          ..sourceCodeLanguage = SourceCodeLanguage.mihon;
    final latestInstalled =
        Source(id: 11, name: 'Inst', lang: 'en', version: '1.2.0')
          ..sourceCodeUrl = '$base/apk/new-tag/inst-v1.2.0.apk'
          ..iconUrl = '$base/icon/new-inst.png'
          ..itemType = ItemType.manga
          ..sourceCodeLanguage = SourceCodeLanguage.mihon;

    await recordRepoSources(
      [latestUninstalled, latestInstalled],
      origin,
      ItemType.manga,
      configuredRepos: [origin],
    );

    final updatedUninstalled = isar.sources.getSync(10)!;
    expect(updatedUninstalled.sourceCodeUrl, '$base/apk/new-tag/ext-v1.2.0.apk');
    expect(updatedUninstalled.version, '1.2.0');
    expect(updatedUninstalled.iconUrl, '$base/icon/new.png');

    final updatedInstalled = isar.sources.getSync(11)!;
    expect(updatedInstalled.version, '1.0.0', reason: 'installed version untouched');
    expect(updatedInstalled.sourceCode, 'GOOD');
    expect(updatedInstalled.iconUrl, '$base/icon/new-inst.png');
  });

  test('installExtensionFromRepos recovers from a stale 404 download URL by refreshing the repo', () async {
    final origin = repo();
    const extSourceId = '99999';
    final expectedId = 'mihon-$extSourceId'.hashCode;
    final stale = Source(id: expectedId, name: 'Stale', lang: 'en', version: '1.0.0')
      ..isAdded = false
      ..isLocal = false
      ..sourceCodeUrl = '$base/apk/deleted-v1.0.0.apk'
      ..itemType = ItemType.manga
      ..sourceCodeLanguage = SourceCodeLanguage.mihon
      ..repo = origin;
    isar.writeTxnSync(() => isar.sources.putSync(stale));

    servedApks['/apk/fresh-v1.1.0.apk'] = apkBytes;
    body = jsonEncode([
      {
        'name': 'Tachiyomi: Stale',
        'pkg': 'eu.kanade.tachiyomi.extension.en.stale',
        'apk': 'fresh-v1.1.0.apk',
        'lang': 'en',
        'code': 2,
        'version': '1.1.0',
        'nsfw': 0,
        'sources': [
          {'name': 'Stale', 'lang': 'en', 'id': extSourceId, 'baseUrl': 'https://stale.test'},
        ],
      },
    ]);

    await installExtensionFromRepos(
      id: expectedId,
      existingSource: stale,
      repos: [origin],
      androidProxyServer: base,
      itemType: ItemType.manga,
    );

    final installed = isar.sources.getSync(expectedId)!;
    expect(installed.isAdded, isTrue);
    expect(installed.version, '1.1.0');
    expect(installed.sourceCodeUrl, '$base/apk/fresh-v1.1.0.apk');
    expect(installed.sourceCode, base64.encode(apkBytes));
  });
}
