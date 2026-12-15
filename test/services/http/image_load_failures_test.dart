import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/services/http/image_load_failures.dart';

void main() {
  final proxy = Uri.parse('http://127.0.0.1:53211/image/abc123token');
  final cdn = Uri.parse('https://cdn.example.com/series/12/page-001.webp');

  group('isLoopbackProxyUrl', () {
    test('knows the proxy on every loopback name', () {
      expect(isLoopbackProxyUrl(proxy), isTrue);
      expect(isLoopbackProxyUrl(Uri.parse('http://localhost:1/image/x')), true);
      expect(isLoopbackProxyUrl(Uri.parse('http://[::1]:1/image/x')), isTrue);
    });

    test('is false for another path or another host', () {
      expect(
        isLoopbackProxyUrl(Uri.parse('http://127.0.0.1:1/resolve')),
        false,
      );
      expect(isLoopbackProxyUrl(cdn), isFalse);
    });
  });

  group('classifyImageFailure', () {
    test('a 404 from the proxy is a token the server no longer knows', () {
      final f = classifyImageFailure(
        proxy,
        status: 404,
        body: 'Image not found',
      );
      expect(f.kind, ImageFailureKind.proxyUnknownImage);
      expect(
        f.describe(),
        'HTTP 404 from the extension server: Image not found',
      );
    });

    test('a 500 from the proxy keeps its message, on one line, bounded', () {
      final message =
          'Extension image request to cdn.example failed\n'
          'with HTTP 403 ${'x' * 400}';
      final f = classifyImageFailure(proxy, status: 500, body: message);
      expect(f.kind, ImageFailureKind.proxyUpstream);
      expect(
        f.detail,
        startsWith(
          'Extension image request to cdn.example '
          'failed with HTTP 403',
        ),
      );
      expect(f.detail!.length, ImageLoadFailure.maxDetailLength);
      expect(f.detail, isNot(contains('\n')));
      expect(f.describe(), startsWith('HTTP 500 from the extension server: '));
    });

    test('a refused connection to the proxy is a server not running', () {
      final f = classifyImageFailure(
        proxy,
        error: const SocketException(
          'Connection refused',
          osError: OSError('Connection refused', 61),
        ),
      );
      expect(f.kind, ImageFailureKind.serverUnreachable);
      expect(f.describe(), startsWith('no answer from the extension server'));
    });

    test('a 403 from a CDN keeps no body and says what it used to', () {
      final f = classifyImageFailure(cdn, status: 403, body: '<html>nope');
      expect(f.kind, ImageFailureKind.httpStatus);
      expect(f.detail, isNull);
      expect(f.describe(), 'HTTP 403');
    });

    test('a timeout is the connection, even on the proxy', () {
      final timeout = TimeoutException('slow', const Duration(seconds: 5));
      expect(
        classifyImageFailure(cdn, error: timeout).kind,
        ImageFailureKind.network,
      );
      final onProxy = classifyImageFailure(proxy, error: timeout);
      expect(onProxy.kind, ImageFailureKind.network);
      expect(onProxy.describe(), contains('extension server'));
    });

    test('another host\'s error reads as it used to', () {
      final error = StateError('NetworkImage is an empty file');
      final f = classifyImageFailure(cdn, error: error);
      expect(f.kind, ImageFailureKind.other);
      expect(f.describe(), error.toString());
    });

    test('never names the image\'s path', () {
      for (final f in [
        classifyImageFailure(proxy, status: 404, body: 'Image not found'),
        classifyImageFailure(proxy, status: 500),
        classifyImageFailure(proxy, error: const SocketException('refused')),
        classifyImageFailure(cdn, status: 403),
      ]) {
        expect(f.describe(), isNot(contains('abc123token')));
        expect(f.describe(), isNot(contains('page-001')));
      }
    });
  });

  group('ImageLoadFailures', () {
    tearDown(ImageLoadFailures.clearAll);

    test('keeps the last ones and drops the oldest', () {
      const failure = ImageLoadFailure(ImageFailureKind.httpStatus, status: 1);
      for (var i = 0; i < ImageLoadFailures.capacity + 1; i++) {
        ImageLoadFailures.record('u$i', failure);
      }
      expect(ImageLoadFailures.of('u0'), isNull);
      expect(ImageLoadFailures.of('u1'), same(failure));
      expect(
        ImageLoadFailures.of('u${ImageLoadFailures.capacity}'),
        same(failure),
      );
    });

    test('a failure recorded again is the newest', () {
      const failure = ImageLoadFailure(ImageFailureKind.httpStatus, status: 1);
      ImageLoadFailures.record('first', failure);
      for (var i = 0; i < ImageLoadFailures.capacity - 1; i++) {
        ImageLoadFailures.record('u$i', failure);
      }
      ImageLoadFailures.record('first', failure);
      ImageLoadFailures.record('one more', failure);
      expect(ImageLoadFailures.of('first'), same(failure));
      expect(ImageLoadFailures.of('u0'), isNull);
    });

    test('a load that succeeds clears its failure', () {
      ImageLoadFailures.record(
        'u',
        const ImageLoadFailure(ImageFailureKind.network),
      );
      ImageLoadFailures.clear('u');
      expect(ImageLoadFailures.of('u'), isNull);
      expect(ImageLoadFailures.of(null), isNull);
    });
  });

  group('imageFailureMessage', () {
    final l10n = AppLocalizationsEn();

    test('says the next step for each cause a reader can act on', () {
      expect(
        imageFailureMessage(
          l10n,
          classifyImageFailure(proxy, error: const SocketException('refused')),
        ),
        'The extension server is not running.',
      );
      expect(
        imageFailureMessage(l10n, classifyImageFailure(proxy, status: 404)),
        'The extension server was restarted after this chapter was opened. '
        'Reload the chapter.',
      );
      expect(
        imageFailureMessage(
          l10n,
          classifyImageFailure(proxy, status: 500, body: 'HTTP 403 upstream'),
        ),
        'The source answered: HTTP 403 upstream',
      );
      expect(
        imageFailureMessage(l10n, classifyImageFailure(proxy, status: 502)),
        'The server answered HTTP 502.',
      );
      expect(
        imageFailureMessage(l10n, classifyImageFailure(cdn, status: 404)),
        'The server answered HTTP 404.',
      );
      expect(
        imageFailureMessage(
          l10n,
          classifyImageFailure(cdn, error: TimeoutException('slow')),
        ),
        'The connection failed.',
      );
    });

    test('says nothing when the cause is unknown', () {
      expect(imageFailureMessage(l10n, null), isNull);
      expect(
        imageFailureMessage(
          l10n,
          classifyImageFailure(cdn, error: StateError('odd')),
        ),
        isNull,
      );
    });
  });
}
