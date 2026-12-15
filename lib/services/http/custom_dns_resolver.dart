import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Looks host names up at the DNS server the user set as "Custom DNS", with
/// plain DNS over UDP.
///
/// When that server cannot be reached the system resolver answers instead:
/// a mistyped or unreachable address would otherwise fail every request the
/// app makes, with nothing on screen pointing at this setting.
class CustomDnsResolver {
  static const _typeA = 1;
  static const _typeAaaa = 28;

  /// A lost datagram is asked for once more before giving up on the server.
  static const _attempts = 2;
  static const _minTtl = 30;
  static const _maxTtl = 300;
  static const _maxCacheEntries = 512;

  static final Map<String, _CacheEntry> _cache = {};

  /// Lookups under way, so a screen full of images from one host asks once.
  static final Map<String, Future<List<String>>> _pending = {};

  static final _random = Random.secure();

  /// The system resolver, asked when [server] gives no usable reply;
  /// replaced in tests.
  @visibleForTesting
  static Future<List<InternetAddress>> Function(String host) systemLookup =
      InternetAddress.lookup;

  /// The addresses of [host] according to [server].
  static Future<List<String>> resolve(
    String host, {
    required InternetAddress server,
    int port = 53,
    Duration timeout = const Duration(seconds: 2),
  }) {
    if (InternetAddress.tryParse(host) != null) return Future.value([host]);
    // "localhost" is this machine whatever a DNS server says (RFC 6761). A
    // public server answers that it knows no such name, which would cut the
    // app off from an extension server or a proxy running on this machine.
    if (host == 'localhost' || host.endsWith('.localhost')) {
      return Future.value(const ['127.0.0.1', '::1']);
    }
    final key = '${server.address}:$port $host';
    final cached = _cache[key];
    if (cached != null && DateTime.now().isBefore(cached.expires)) {
      return Future.value(cached.addresses);
    }
    return _pending[key] ??= _lookUp(key, host, server, port, timeout)
        .whenComplete(() {
          // A block, not an arrow: remove() returns this very future, and
          // whenComplete would wait for it before completing it.
          _pending.remove(key);
        });
  }

  @visibleForTesting
  static void clearCache() => _cache.clear();

  static Future<List<String>> _lookUp(
    String key,
    String host,
    InternetAddress server,
    int port,
    Duration timeout,
  ) async {
    try {
      var answer = await _ask(host, _typeA, server, port, timeout);
      if (answer.addresses.isEmpty) {
        answer = await _ask(host, _typeAaaa, server, port, timeout);
      }
      // No address is an answer too (an unknown or blocked name): asking the
      // system resolver here would undo the user's choice of server.
      if (answer.addresses.isNotEmpty) {
        _remember(key, answer.addresses, answer.ttl.clamp(_minTtl, _maxTtl));
      }
      return answer.addresses;
    } catch (_) {
      // Unreachable server, or a reply that is not DNS.
      try {
        final addresses = [
          for (final address in await systemLookup(host)) address.address,
        ];
        // Kept for the shortest time: without it every new connection would
        // first wait out the attempts above on a server that never answers.
        if (addresses.isNotEmpty) _remember(key, addresses, _minTtl);
        return addresses;
      } catch (_) {
        return const [];
      }
    }
  }

  static void _remember(String key, List<String> addresses, int seconds) {
    if (_cache.length >= _maxCacheEntries) {
      final now = DateTime.now();
      _cache.removeWhere((_, entry) => !now.isBefore(entry.expires));
      if (_cache.length >= _maxCacheEntries) _cache.clear();
    }
    _cache[key] = _CacheEntry(
      addresses,
      DateTime.now().add(Duration(seconds: seconds)),
    );
  }

  static Future<DnsAnswer> _ask(
    String host,
    int type,
    InternetAddress server,
    int port,
    Duration timeout,
  ) async {
    final id = _random.nextInt(0x10000);
    final query = buildDnsQuery(host, type: type, id: id);
    final socket = await RawDatagramSocket.bind(
      server.type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0,
    );
    final reply = Completer<DnsAnswer>();
    final subscription = socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null || reply.isCompleted) return;
        // Only the server asked may answer, and only this question.
        if (datagram.address != server || datagram.port != port) return;
        try {
          final answer = parseDnsResponse(datagram.data, id: id);
          if (answer != null) reply.complete(answer);
        } catch (error, stack) {
          reply.completeError(error, stack);
        }
      },
      // Some systems report a closed port as an error on the socket: it ends
      // the wait at once, where it would otherwise go unhandled.
      onError: (Object error, StackTrace stack) {
        if (!reply.isCompleted) reply.completeError(error, stack);
      },
    );
    try {
      for (var attempt = 1; ; attempt++) {
        socket.send(query, server, port);
        try {
          return await reply.future.timeout(timeout);
        } on TimeoutException {
          if (attempt >= _attempts) rethrow;
        }
      }
    } finally {
      await subscription.cancel();
      socket.close();
    }
  }
}

class _CacheEntry {
  _CacheEntry(this.addresses, this.expires);

  final List<String> addresses;
  final DateTime expires;
}

/// The addresses in a DNS reply, and for how many seconds they hold.
class DnsAnswer {
  const DnsAnswer(this.addresses, this.ttl);

  final List<String> addresses;
  final int ttl;
}

/// A recursive DNS query for [host]'s records of [type] (1 for A, 28 for
/// AAAA).
Uint8List buildDnsQuery(String host, {required int type, required int id}) {
  final bytes = BytesBuilder()
    ..add([id >> 8, id & 0xff])
    // Recursion desired; one question; one additional record (EDNS below).
    ..add([0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 1]);
  for (final label in host.split('.')) {
    if (label.isEmpty) continue;
    final units = label.codeUnits;
    if (units.length > 63 || units.any((unit) => unit > 0x7f)) {
      throw FormatException('Not a DNS name', host);
    }
    bytes
      ..addByte(units.length)
      ..add(units);
  }
  bytes
    ..addByte(0)
    ..add([type >> 8, type & 0xff, 0, 1])
    // EDNS0, accepting 1232 bytes: without it a reply is cut at 512 bytes,
    // which the CNAME chain of a CDN host can exceed.
    ..add([0, 0, 41, 0x04, 0xd0, 0, 0, 0, 0, 0, 0]);
  return bytes.toBytes();
}

/// The A and AAAA records in the DNS reply [data]; null when it is not the
/// reply to query [id]. Throws a [FormatException] on a malformed reply.
DnsAnswer? parseDnsResponse(Uint8List data, {required int id}) {
  if (data.length < 12) throw const FormatException('Short DNS reply');
  int u16(int offset) {
    if (offset + 2 > data.length) {
      throw const FormatException('Truncated DNS reply');
    }
    return data[offset] << 8 | data[offset + 1];
  }

  int skipName(int offset) {
    while (true) {
      if (offset >= data.length) {
        throw const FormatException('Truncated DNS reply');
      }
      final length = data[offset];
      if (length == 0) return offset + 1;
      // A pointer to a name seen earlier ends the name.
      if (length & 0xc0 == 0xc0) return offset + 2;
      offset += length + 1;
    }
  }

  final flags = u16(2);
  if (u16(0) != id || flags & 0x8000 == 0) return null;
  // A refusal or an unknown name: an answer, with no address in it.
  if (flags & 0x000f != 0) return const DnsAnswer([], 0);

  var offset = 12;
  for (var question = u16(4); question > 0; question--) {
    offset = skipName(offset) + 4;
  }
  final addresses = <String>[];
  int? ttl;
  for (var record = u16(6); record > 0; record--) {
    // A reply cut short by the server still carries whole records first.
    if (offset >= data.length) break;
    offset = skipName(offset);
    final type = u16(offset);
    final recordTtl = u16(offset + 4) << 16 | u16(offset + 6);
    final length = u16(offset + 8);
    offset += 10;
    if (offset + length > data.length) {
      throw const FormatException('Truncated DNS reply');
    }
    if ((type == 1 && length == 4) || (type == 28 && length == 16)) {
      addresses.add(
        InternetAddress.fromRawAddress(
          Uint8List.sublistView(data, offset, offset + length),
        ).address,
      );
      ttl = ttl == null ? recordTtl : min(ttl, recordTtl);
    }
    offset += length;
  }
  // Cut short (the TC flag) before any address: the rest would take a query
  // over TCP, which is not made, so this is no answer to act on.
  if (addresses.isEmpty && flags & 0x0200 != 0) {
    throw const FormatException('Truncated DNS reply');
  }
  return DnsAnswer(addresses, ttl ?? 0);
}
