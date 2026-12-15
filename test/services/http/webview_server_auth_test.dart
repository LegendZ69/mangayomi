import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/remote_webview/remote_webview_host.dart';

/// The local webview server loads URLs and runs scripts in a WebView that
/// shares the app's cookies. Its POST routes used to answer anyone who could
/// reach the loopback port: a web page in a browser, or any local process.
void main() {
  late HttpClient client;

  setUp(() async {
    await webviewServer();
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await stopwebviewServer();
  });

  Future<int> post(
    String path, {
    Map<String, String> headers = const {},
    String body = '{}',
  }) async {
    final request = await client.postUrl(
      Uri.parse('http://127.0.0.1:$cfPort$path'),
    );
    headers.forEach(request.headers.set);
    request.write(body);
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  }

  for (final path in ['/resolve_cf', '/evaluateJavascriptViaWebview']) {
    group(path, () {
      test('refuses a request without the token', () async {
        expect(await post(path), HttpStatus.forbidden);
        expect(
          await post(path, headers: {RemoteWebViewHost.tokenHeader: 'nope'}),
          HttpStatus.forbidden,
        );
      });

      test('refuses a web page even if it learned the token', () async {
        expect(
          await post(
            path,
            headers: {
              ...webviewBridgeHeaders(),
              'origin': 'https://evil.example',
            },
            body: jsonEncode({'url': 'https://site.example'}),
          ),
          HttpStatus.forbidden,
        );
      });

      test('refuses a URL that is not a web page', () async {
        // A file: URL had the WebView read a local file for the extension.
        final request = await client.postUrl(
          Uri.parse('http://127.0.0.1:$cfPort$path'),
        );
        webviewBridgeHeaders().forEach(request.headers.set);
        request.write(jsonEncode({'url': 'file:///etc/hosts'}));
        final response = await request.close();
        final body = await utf8.decodeStream(response);

        expect(response.statusCode, HttpStatus.badRequest);
        expect(body, contains('Only http and https'));
      });

      test('lets the app in with the token', () async {
        // Past the check, a body without a url is turned down as a bad
        // request before any WebView is created.
        expect(
          await post(path, headers: webviewBridgeHeaders()),
          HttpStatus.badRequest,
        );
      });
    });
  }

  test('the token is the one the in-app callers send', () {
    expect(webviewBridgeToken, isNotEmpty);
    expect(webviewBridgeHeaders(), {
      RemoteWebViewHost.tokenHeader: webviewBridgeToken,
    });
  });
}
