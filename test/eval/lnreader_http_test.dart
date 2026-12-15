import 'dart:convert';
import 'dart:io';

import 'package:flutter_qjs/flutter_qjs.dart' hide getJavascriptRuntime;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/eval/lnreader/http.dart';
import 'package:mangayomi/eval/lnreader/js_polyfills.dart';
import 'package:mangayomi/eval/lnreader/service.dart';
import 'package:mangayomi/services/http/m_client.dart';

/// fetchApi and the browser objects LNReader plugins build requests with.
void main() {
  late JavascriptRuntime runtime;

  setUp(() {
    runtime = getJavascriptRuntime();
    JsPolyfills(runtime).init();
    JsHttpClient(runtime).init();
  });

  dynamic eval(String code) {
    final result = runtime.evaluate(code);
    expect(result.isError, isFalse, reason: result.stringResult);
    return result.rawResult;
  }

  group('fetchApi sends', () {
    late HttpServer server;
    late String url;
    // What the server last received, as "content-type | body".
    late String received;
    final previousFactory = MClient.rhttpClientFactory;

    setUp(() async {
      // The native client needs the Rust library.
      MClient.rhttpPool.clear();
      MClient.rhttpClientFactory = (_) => http.Client();
      addTearDown(() {
        MClient.rhttpClientFactory = previousFactory;
        MClient.rhttpPool.clear();
      });
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      url = 'http://${server.address.address}:${server.port}/';
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        received = '${request.headers.contentType?.mimeType} | $body';
        await request.response.close();
      });
    });

    Future<void> fetch(String init) async {
      final evaluated = await runtime.evaluateAsync('''
        (async () => {
          const res = await fetchApi(${jsonEncode(url)}, $init);
          return String(res.status);
        })()
      ''');
      final result = await runtime.handlePromise(evaluated);
      expect(result.isError, isFalse, reason: result.stringResult);
      expect(result.stringResult, '200');
    }

    test('a JSON body that is already text as it is', () async {
      await fetch('''{
        method: "POST",
        headers: {"Content-Type": "application/json"},
        body: JSON.stringify({query: "hero", page: 2})
      }''');

      expect(received, 'application/json | {"query":"hero","page":2}');
    });

    test('a FormData body as a form, repeated names included', () async {
      await fetch('''(() => {
        const form = new FormData();
        form.append("genre[]", "a");
        form.append("genre[]", "b");
        form.append("page", 3);
        return {method: "POST", body: form};
      })()''');

      expect(
        received,
        'application/x-www-form-urlencoded | '
        'genre%5B%5D=a&genre%5B%5D=b&page=3',
      );
    });

    test('a URLSearchParams body as a form', () async {
      await fetch('''{
        method: "POST",
        body: new URLSearchParams({action: "list", q: "a b"})
      }''');

      expect(received, 'application/x-www-form-urlencoded | action=list&q=a+b');
    });
  });

  group('URL', () {
    test('is its href as a string', () {
      eval('var url = new URL("https://example.com/novel/list?page=2");');

      expect(eval('url.toString()'), 'https://example.com/novel/list?page=2');
      expect(eval('String(url)'), 'https://example.com/novel/list?page=2');
      expect(eval('`\${url}`'), 'https://example.com/novel/list?page=2');
      expect(
        eval('JSON.stringify([url])'),
        '["https://example.com/novel/list?page=2"]',
      );
      expect(eval('url instanceof URL'), true);
    });

    test('resolves a relative address against its base', () {
      for (final (input, base, href) in [
        (
          '/novel/abc',
          'https://example.com/list/page',
          'https://example.com/novel/abc',
        ),
        ('novel/abc', 'https://example.com', 'https://example.com/novel/abc'),
        (
          '../b?x=1',
          'https://example.com/a/c/d',
          'https://example.com/a/b?x=1',
        ),
        (
          '//cdn.example.com/c.jpg',
          'https://example.com/',
          'https://cdn.example.com/c.jpg',
        ),
        ('https://other.com/x', 'https://example.com/', 'https://other.com/x'),
      ]) {
        expect(
          eval('new URL(${jsonEncode(input)}, ${jsonEncode(base)}).href'),
          href,
          reason: '$input against $base',
        );
      }
      expect(
        eval('new URL("novel/abc", "https://example.com").hostname'),
        'example.com',
      );
      expect(
        eval('new URL("x", new URL("https://example.com/a/b")).href'),
        'https://example.com/a/x',
      );
    });

    test('searchParams encode, decode and write back', () {
      eval('''
        var url = new URL("https://example.com/search?page=2&q=old%20one");
        var before = url.searchParams.get("q");
        url.searchParams.set("q", "a b&c");
        url.searchParams.append("tag", "x/y");
      ''');

      expect(eval('before'), 'old one');
      expect(eval('url.search'), '?page=2&q=a+b%26c&tag=x%2Fy');
      expect(eval('url.searchParams.get("q")'), 'a b&c');
      expect(
        eval('url.toString()'),
        'https://example.com/search?page=2&q=a+b%26c&tag=x%2Fy',
      );
    });
  });
}
