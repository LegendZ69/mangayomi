import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/custom_dns_resolver.dart';

/// A DNS reply to [query] carrying [records] as (type, rdata) pairs.
Uint8List _reply(
  Uint8List query,
  List<(int, List<int>)> records, {
  int rcode = 0,
  bool truncated = false,
}) {
  // The question ends 4 bytes after the root label that closes its name.
  final questionEnd = query.indexOf(0, 12) + 5;
  final bytes = BytesBuilder()
    ..add([query[0], query[1], truncated ? 0x83 : 0x81, 0x80 | rcode])
    ..add([0, 1, 0, records.length])
    ..add([0, 0, 0, 0])
    ..add(query.sublist(12, questionEnd));
  for (final (type, rdata) in records) {
    bytes
      // The name, as a pointer back to the question.
      ..add([0xc0, 0x0c, 0, type, 0, 1])
      ..add([0, 0, 0, 120])
      ..add([0, rdata.length])
      ..add(rdata);
  }
  return bytes.toBytes();
}

void main() {
  late RawDatagramSocket server;
  var queries = 0;
  // What the fake server answers for an A (1) and an AAAA (28) question.
  late List<(int, List<int>)> Function(int type) records;
  var rcode = 0;
  var answering = true;
  final systemLookup = CustomDnsResolver.systemLookup;

  setUp(() async {
    CustomDnsResolver.clearCache();
    queries = 0;
    rcode = 0;
    answering = true;
    server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = server.receive();
      if (datagram == null) return;
      queries++;
      if (!answering) return;
      final query = datagram.data;
      final type = query[query.indexOf(0, 12) + 2];
      server.send(
        _reply(query, records(type), rcode: rcode),
        datagram.address,
        datagram.port,
      );
    });
  });

  tearDown(() {
    CustomDnsResolver.systemLookup = systemLookup;
    server.close();
  });

  Future<List<String>> resolve(String host) => CustomDnsResolver.resolve(
    host,
    server: InternetAddress.loopbackIPv4,
    port: server.port,
    timeout: const Duration(milliseconds: 300),
  );

  test('returns the host\'s addresses, never the server\'s own', () async {
    records = (type) => type == 1
        ? [
            // A CNAME first, as a CDN host has.
            (5, [3, 99, 100, 110, 0]),
            (1, [93, 184, 216, 34]),
            (1, [93, 184, 216, 35]),
          ]
        : [];

    final addresses = await resolve('example.com');

    expect(addresses, ['93.184.216.34', '93.184.216.35']);
    expect(addresses, isNot(contains('127.0.0.1')));
  });

  test('asks once for a host it already knows', () async {
    records = (type) => type == 1
        ? [
            (1, [10, 0, 0, 7]),
          ]
        : [];

    final together = await Future.wait([
      resolve('cdn.example'),
      resolve('cdn.example'),
    ]);
    final later = await resolve('cdn.example');

    expect(together, everyElement(['10.0.0.7']));
    expect(later, ['10.0.0.7']);
    expect(queries, 1);
  });

  test('falls back to IPv6 when the host has no IPv4 address', () async {
    records = (type) => type == 28
        ? [
            (28, [0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
          ]
        : [];

    expect(await resolve('v6.example'), ['2001:db8::1']);
  });

  test('a name the server does not know has no address', () async {
    rcode = 3;
    records = (_) => [];

    expect(await resolve('blocked.example'), isEmpty);
  });

  test('a silent server leaves the lookup to the system resolver', () async {
    answering = false;
    records = (_) => [];
    var asked = 0;
    CustomDnsResolver.systemLookup = (host) async {
      asked++;
      return [InternetAddress('192.0.2.7')];
    };

    final addresses = await resolve('silent.example');

    expect(queries, greaterThan(1), reason: 'asked again before giving up');
    expect(addresses, [
      '192.0.2.7',
    ], reason: 'answered by the system, not by the DNS server setting');

    // The next connection does not wait for the silent server again.
    final sent = queries;
    expect(await resolve('silent.example'), ['192.0.2.7']);
    expect(queries, sent);
    expect(asked, 1);
  });

  test('localhost is this machine, whatever the server would say', () async {
    rcode = 3;
    records = (_) => [];

    for (final host in ['localhost', 'server.localhost']) {
      final addresses = await resolve(host);

      expect(addresses, isNotEmpty);
      expect(addresses.every((a) => InternetAddress(a).isLoopback), isTrue);
    }
    expect(queries, 0);
  });

  test('an address needs no lookup', () async {
    records = (_) => [];

    expect(await resolve('192.0.2.10'), ['192.0.2.10']);
    expect(queries, 0);
  });

  group('wire format', () {
    test('a query names the host label by label and asks recursively', () {
      final query = buildDnsQuery('a.example.com', type: 1, id: 0x1234);

      expect(query.sublist(0, 4), [0x12, 0x34, 0x01, 0x00]);
      expect(query.sublist(12, 27), [
        1, 0x61, //
        7, ...'example'.codeUnits,
        3, ...'com'.codeUnits,
        0,
      ]);
      expect(query.sublist(27, 31), [0, 1, 0, 1]);
    });

    test('a reply to another query is ignored', () {
      final query = buildDnsQuery('example.com', type: 1, id: 7);
      final reply = _reply(query, [
        (1, [1, 2, 3, 4]),
      ]);

      expect(parseDnsResponse(reply, id: 8), isNull);
      expect(parseDnsResponse(query, id: 7), isNull, reason: 'not a reply');
      expect(parseDnsResponse(reply, id: 7)!.addresses, ['1.2.3.4']);
      expect(parseDnsResponse(reply, id: 7)!.ttl, 120);
    });

    test('a reply cut short before any address is not an answer', () {
      final query = buildDnsQuery('example.com', type: 1, id: 7);

      expect(
        () => parseDnsResponse(_reply(query, [], truncated: true), id: 7),
        throwsFormatException,
      );
      expect(
        parseDnsResponse(
          _reply(query, [
            (1, [1, 2, 3, 4]),
          ], truncated: true),
          id: 7,
        )!.addresses,
        ['1.2.3.4'],
      );
    });

    test('a reply that is not DNS is an error, not an answer', () {
      expect(
        () => parseDnsResponse(Uint8List.fromList([1, 2, 3]), id: 1),
        throwsFormatException,
      );
    });
  });
}
