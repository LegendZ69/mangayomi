import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/doh/doh_providers.dart';
import 'package:mangayomi/services/http/doh/doh_resolver.dart';

const _chosen = DoHProvider(
  id: 7001,
  name: 'Chosen',
  url: 'https://chosen.example/dns-query',
  bootstrapIPs: ['192.0.2.53'],
  description: '',
  region: '',
);

void main() {
  final providerQuery = DoHResolver.providerQuery;
  final systemLookup = DoHResolver.systemLookup;
  // The providers asked, as (provider name, host, record type).
  final asked = <(String, String, String)>[];
  late Future<List<String>> Function(String host, String type) answer;
  var systemAsked = 0;

  setUp(() {
    DoHResolver.reset();
    asked.clear();
    systemAsked = 0;
    DoHResolver.providerQuery = (host, provider, type) {
      asked.add((provider.name, host, type));
      if (provider.id != _chosen.id) {
        return Future.value(const ['198.51.100.99']);
      }
      return answer(host, type);
    };
    DoHResolver.systemLookup = (host) async {
      systemAsked++;
      return [InternetAddress('192.0.2.7')];
    };
  });

  tearDown(() {
    DoHResolver.providerQuery = providerQuery;
    DoHResolver.systemLookup = systemLookup;
  });

  Future<List<String>> resolve(String host) =>
      DoHResolver.resolve(host, provider: _chosen);

  test('a burst of connections to one host all get its address', () async {
    answer = (_, type) async => type == 'A' ? const ['203.0.113.1'] : const [];

    final answers = await Future.wait([
      for (var i = 0; i < 30; i++) resolve('covers.example'),
    ]);
    // And again once it is cached.
    answers.addAll([
      for (var i = 0; i < 20; i++) await resolve('covers.example'),
    ]);

    expect(answers, everyElement(['203.0.113.1']));
    expect(asked, hasLength(1), reason: 'one lookup answers them all');
  });

  test('a name with no address is not sent to other providers', () async {
    answer = (_, _) async => const [];

    expect(await resolve('gone.example'), isEmpty);
    expect(await resolve('gone.example'), isEmpty);

    expect(asked.map((q) => q.$1).toSet(), {'Chosen'});
    expect(asked, hasLength(2), reason: 'A, then AAAA, asked once');
    expect(systemAsked, 0);
  });

  test('an unreachable provider leaves the lookup to the system', () async {
    answer = (_, _) => Future.error(const SocketException('unreachable'));

    expect(await resolve('site.example'), ['192.0.2.7']);
    expect(await resolve('site.example'), ['192.0.2.7']);

    expect(asked.map((q) => q.$1).toSet(), {'Chosen'});
    expect(systemAsked, 1, reason: 'the next connection does not wait again');
  });

  test('localhost and addresses need no lookup', () async {
    answer = (_, _) => Future.error(StateError('not asked'));

    expect(await resolve('localhost'), ['127.0.0.1', '::1']);
    expect(await resolve('server.localhost'), ['127.0.0.1', '::1']);
    expect(await resolve('192.0.2.10'), ['192.0.2.10']);
    expect(asked, isEmpty);
    expect(systemAsked, 0);
  });

  test('a provider that speaks only the DNS wire format answers', () async {
    // As Mullvad, Quad9 and most presets: RFC 8484, no JSON.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final dns = request.uri.queryParameters['dns'];
      if (request.headers.value('accept') != 'application/dns-message' ||
          dns == null) {
        request.response.statusCode = HttpStatus.unsupportedMediaType;
        await request.response.close();
        return;
      }
      final query = base64Url.decode(base64Url.normalize(dns));
      // The question ends 4 bytes after the root label that closes its name.
      final questionEnd = query.indexOf(0, 12) + 5;
      final type = query[questionEnd - 3];
      final reply = BytesBuilder()
        ..add([query[0], query[1], 0x81, 0x80, 0, 1, 0, type == 1 ? 1 : 0])
        ..add([0, 0, 0, 0])
        ..add(query.sublist(12, questionEnd));
      if (type == 1) {
        reply.add([0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 203, 0, 113, 5]);
      }
      request.response.headers.contentType = ContentType(
        'application',
        'dns-message',
      );
      request.response.add(reply.toBytes());
      await request.response.close();
    });
    DoHResolver.providerQuery = providerQuery;

    final ips = await DoHResolver.resolve(
      'site.example',
      provider: DoHProvider(
        id: 7002,
        name: 'Wire only',
        url: 'http://127.0.0.1:${server.port}/dns-query',
        bootstrapIPs: const ['127.0.0.1'],
        description: '',
        region: '',
      ),
    );

    expect(ips, ['203.0.113.5']);
    expect(systemAsked, 0);
  });
}
