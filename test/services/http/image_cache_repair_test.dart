// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/services/http/loopback_cover_recovery.dart';
import 'package:mangayomi/services/m_extension_server.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationCachePath() async => path;
}

/// A 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);
final _notAnImage = utf8.encode('<html><body>Rate limited</body></html>');

void main() {
  late Directory directory;
  late HttpServer server;
  late PathProviderPlatform previousPaths;
  final hits = <String, int>{};

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400; these go to the local
    // server below.
    HttpOverrides.global = null;
    directory = Directory.systemTemp.createTempSync('image_cache_repair');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      hits[path] = (hits[path] ?? 0) + 1;
      switch (path) {
        case '/cover.png':
        case '/image/tok1':
          request.response
            ..headers.contentType = ContentType('image', 'png')
            ..add(_png);
        case '/error-page':
          // An error page answered as a success, as rate limiters do.
          request.response.add(_notAnImage);
        default:
          request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
  });

  tearDownAll(() async {
    await server.close(force: true);
    PathProviderPlatform.instance = previousPaths;
    directory.deleteSync(recursive: true);
  });

  setUp(hits.clear);

  String url(String path) => 'http://127.0.0.1:${server.port}$path';

  File cacheFile(String key) =>
      File(p.join(directory.path, 'cacheimagecover', key));

  CustomExtendedNetworkImageProvider provider(String path, String key) =>
      CustomExtendedNetworkImageProvider(url(path), cacheKey: key, retries: 1);

  Future<ui.Image> load(CustomExtendedNetworkImageProvider provider) {
    final loaded = Completer<ui.Image>();
    provider
        .loadImage(
          provider,
          (buffer, {getTargetSize}) =>
              ui.instantiateImageCodecFromBuffer(buffer),
        )
        .addListener(
          ImageStreamListener(
            (info, _) => loaded.complete(info.image),
            onError: (error, stack) => loaded.completeError(error, stack),
          ),
        );
    return loaded.future;
  }

  test('a cache file that does not decode is replaced by the image', () async {
    final file = cacheFile('truncated')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_png.sublist(0, 20));

    final image = await load(provider('/cover.png', 'truncated'));

    expect((image.width, image.height), (1, 1));
    expect(file.readAsBytesSync(), _png, reason: 'the good copy is cached');
    expect(hits['/cover.png'], 1);

    // The next load is served from the repaired file.
    await load(provider('/cover.png', 'truncated'));
    expect(hits['/cover.png'], 1, reason: 'not downloaded again');
  });

  test('a download that is not an image does not stay cached', () async {
    Object? failure;
    try {
      await load(provider('/error-page', 'error-page'));
    } catch (error) {
      failure = error;
    }

    expect(failure, isA<StateError>());
    expect(cacheFile('error-page').existsSync(), isFalse);
    expect(hits['/error-page'], 1, reason: 'the same bytes are not re-fetched');
  });

  test(
    'a cached error page gives way to nothing when the retry fails',
    () async {
      final file = cacheFile('gone')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_notAnImage);

      await expectLater(
        load(provider('/gone.png', 'gone')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Cause: HTTP 404'),
          ),
        ),
      );
      expect(file.existsSync(), isFalse);
    },
  );

  test('the error names why the download failed', () async {
    await expectLater(
      load(provider('/missing.png', 'missing')),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains(url('/missing.png')), contains('Cause: HTTP 404')),
        ),
      ),
    );
    expect(cacheFile('missing').existsSync(), isFalse);
  });

  test(
    'a bounded image that failed waits to be asked again, unless evicted',
    () async {
      CustomExtendedNetworkImageProvider bounded() =>
          CustomExtendedNetworkImageProvider(
            url('/dead.png'),
            cacheKey: 'dead',
            retries: 1,
            timeLimit: const Duration(seconds: 5),
          );

      await expectLater(load(bounded()), throwsStateError);
      final asked = hits['/dead.png']!;
      await expectLater(load(bounded()), throwsStateError);
      expect(hits['/dead.png'], asked, reason: 'the remount answers at once');

      await bounded().evict();
      await expectLater(load(bounded()), throwsStateError);
      expect(hits['/dead.png'], greaterThan(asked), reason: 'evicted: asked');
    },
  );

  test(
    'prefetch still gets null, not an error, for a failed download',
    () async {
      expect(
        await provider('/missing.png', 'prefetch-miss').getNetworkImageData(),
        isNull,
      );
      expect(
        await provider('/cover.png', 'prefetch-hit').getNetworkImageData(),
        _png,
      );
      expect(cacheFile('prefetch-hit').readAsBytesSync(), _png);
    },
  );

  test(
    'a cached loopback extension-server cover is never deleted by cacheMaxAge',
    () async {
      const tokenUrl = 'http://127.0.0.1:1/image/preserved-token';
      final key = CustomExtendedNetworkImageProvider.normalizeCacheUrl(tokenUrl);
      final file = cacheFile('loopback-age')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_png)
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 60)));

      final img = await load(
        CustomExtendedNetworkImageProvider(
          tokenUrl,
          cacheKey: 'loopback-age',
          cacheMaxAge: const Duration(days: 7),
          retries: 1,
        ),
      );
      expect(key, 'http://127.0.0.1/image/preserved-token');
      expect((img.width, img.height), (1, 1));
      expect(file.existsSync(), isTrue);
    },
  );

  test(
    'LoopbackCoverRecovery waits for the extension server and recovers each manga once',
    () async {
      LoopbackCoverRecovery.resetForTest();
      final prevPhase = MExtensionServerPlatform.phase.value;
      addTearDown(() {
        MExtensionServerPlatform.phase.value = prevPhase;
        LoopbackCoverRecovery.resetForTest();
      });

      final recovered = <int>[];
      final done = Completer<void>();
      LoopbackCoverRecovery.recoverOverride = (id) async {
        recovered.add(id);
        if (!done.isCompleted) done.complete();
      };

      MExtensionServerPlatform.phase.value = ExtensionServerPhase.starting;
      LoopbackCoverRecovery.track(42, 'http://127.0.0.1:59185/image/abc');
      LoopbackCoverRecovery.onLoopbackLoadFailed(
        'http://127.0.0.1:51546/image/abc',
      );
      LoopbackCoverRecovery.onLoopbackLoadFailed(
        'http://127.0.0.1:51546/image/abc',
      );
      expect(recovered, isEmpty, reason: 'waits until server is running');

      MExtensionServerPlatform.phase.value = ExtensionServerPhase.running;
      await done.future.timeout(const Duration(seconds: 2));
      expect(recovered, [42]);

      // A later failure for the same manga in this session does not re-queue.
      LoopbackCoverRecovery.onLoopbackLoadFailed(
        'http://127.0.0.1:56214/image/abc',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(recovered, [42]);
    },
  );

  test(
    'a stale loopback port rewrites to the live extension server port',
    () async {
      await Isar.initializeIsarCore(download: true);
      final dbDir = Directory.systemTemp.createTempSync('loopback_rewrite');
      isar = await Isar.open(
        [SourceSchema, SettingsSchema],
        directory: dbDir.path,
        name: 'loopback_rewrite_${dbDir.path.hashCode}',
      );
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (dbDir.existsSync()) dbDir.deleteSync(recursive: true);
      });
      isar.writeTxnSync(() {
        isar.settings.putSync(
          Settings()
            ..id = 227
            ..androidProxyServer = 'http://127.0.0.1:${server.port}',
        );
      });

      final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = dead.port;
      await dead.close();

      final img = await load(
        CustomExtendedNetworkImageProvider(
          'http://127.0.0.1:$deadPort/image/tok1',
          cacheKey: 'rewrite-test',
          retries: 1,
        ),
      );
      expect((img.width, img.height), (1, 1));
      expect(hits['/image/tok1'], 1);
    },
  );
}
