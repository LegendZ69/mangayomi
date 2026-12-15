import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/services/http/custom_dns_resolver.dart';
import 'package:mangayomi/services/http/doh/doh_providers.dart';

/// Cache entry with dynamic TTL
class _CacheEntry {
  final List<String> ips;
  final DateTime timestamp;
  final int ttl; // in seconds

  _CacheEntry(this.ips, this.timestamp, {this.ttl = 300}); // default 5 min

  bool get isExpired => DateTime.now().difference(timestamp).inSeconds > ttl;
}

/// Provider stats for circuit breaker
class _ProviderStats {
  int successCount = 0;
  int failureCount = 0;
  DateTime lastFailure = DateTime.now();
  bool isCircuitOpen = false;

  double get successRate => (successCount + failureCount) == 0
      ? 100
      : (successCount / (successCount + failureCount)) * 100;

  bool shouldRetry() {
    if (!isCircuitOpen) return true;
    // Retry after 1 minute if circuit is open
    return DateTime.now().difference(lastFailure).inSeconds > 60;
  }
}

/// DoH (DNS-over-HTTPS) Resolver
class DoHResolver {
  /// Cache for resolved domains with dynamic TTL
  static final Map<String, _CacheEntry> _cache = {};

  /// Provider statistics for circuit breaker
  static final Map<int, _ProviderStats> _providerStats = {};

  /// Rate limiting (max requests per second per host)
  static final Map<String, List<DateTime>> _requestHistory = {};
  static const int _maxRequestsPerSecond = 10;

  static const Duration _requestTimeout = Duration(seconds: 5);

  /// How long an answer without addresses, or the system resolver's answer
  /// after the provider failed, is kept: without it every new connection to
  /// a dead name would ask again.
  static const int _shortTtl = 30;

  /// Lookups under way, so a screen full of images from one host asks once.
  static final Map<String, Future<List<String>>> _pending = {};

  /// Asks [provider] for the [recordType] records of a host; replaced in
  /// tests.
  @visibleForTesting
  static Future<List<String>> Function(
    String host,
    DoHProvider provider,
    String recordType,
  )
  providerQuery = _queryDoHViaHostname;

  /// The system resolver, asked when the provider gives no usable reply;
  /// replaced in tests.
  @visibleForTesting
  static Future<List<InternetAddress>> Function(String host) systemLookup =
      InternetAddress.lookup;

  @visibleForTesting
  static void reset() {
    _cache.clear();
    _pending.clear();
    _providerStats.clear();
    _requestHistory.clear();
  }

  /// Resolve hostname using specified DoH provider with A and AAAA records
  /// Uses bootstrap IPs to avoid circular DNS resolution
  static Future<List<String>> resolve(
    String host, {
    DoHProvider? provider,
    bool ipv6 = true,
  }) {
    // Use default (Cloudflare) if not specified
    provider ??= DoHProviders.cloudflare;

    if (InternetAddress.tryParse(host) != null) return Future.value([host]);
    // "localhost" is this machine whatever a DNS server says (RFC 6761). A
    // public resolver knows no such name, which would cut the app off from
    // an extension server or a proxy running on this machine.
    if (host == 'localhost' || host.endsWith('.localhost')) {
      return Future.value(const ['127.0.0.1', '::1']);
    }

    // Validate bootstrap IPs
    if (provider.bootstrapIPs.isEmpty) {
      _log('Provider ${provider.name} has no bootstrap IPs', isError: true);
      return Future.value(const []);
    }

    // Check cache first (cache key includes both host and provider). Before
    // the rate limit: every new connection asks again, and a grid of covers
    // from one host refused its cached answer past the tenth.
    final cacheKey = '$host:${provider.id}';
    final cached = _cache[cacheKey];
    if (cached != null && !cached.isExpired) {
      _log('Cache hit for $host on ${provider.name}');
      return Future.value(cached.ips);
    }

    return _pending[cacheKey] ??= _lookUp(host, provider, cacheKey, ipv6: ipv6)
        .whenComplete(() {
          // A block, not an arrow: remove() returns this very future, and
          // whenComplete would wait for it before completing it.
          _pending.remove(cacheKey);
        });
  }

  static Future<List<String>> _lookUp(
    String host,
    DoHProvider provider,
    String cacheKey, {
    required bool ipv6,
  }) async {
    // Rate limiting check
    if (!_checkRateLimit(host)) {
      _log('Rate limit exceeded for $host', isError: true);
      return [];
    }

    try {
      // Try resolution with specified provider
      var ips = await _resolveFromProvider(host, provider);

      // If no IPv4, try IPv6
      if (ips != null && ips.isEmpty && ipv6) {
        _log('No IPv4 for $host, trying IPv6');
        ips = await _resolveFromProvider(host, provider, recordType: 'AAAA');
      }

      if (ips != null) {
        if (ips.isNotEmpty) {
          _getProviderStats(provider.id).successCount++;
          // Cache with dynamic TTL (default 5 min)
          _cache[cacheKey] = _CacheEntry(ips, DateTime.now(), ttl: 300);
        } else {
          // No address is an answer too (an unknown or blocked name). Asking
          // every other preset resolver, as this did, sent the name to
          // providers the user did not pick, on every new connection.
          _cache[cacheKey] = _CacheEntry(ips, DateTime.now(), ttl: _shortTtl);
        }
        return ips;
      }
    } catch (e) {
      _getProviderStats(provider.id).failureCount++;
      _getProviderStats(provider.id).lastFailure = DateTime.now();
      _log('Error resolving $host: $e', isError: true);
    }

    // The provider could not be asked (unreachable, circuit open): the
    // system resolver answers, as it would without DoH, rather than every
    // other provider in the list.
    _log('Resolution failed with ${provider.name}, using system resolver');
    try {
      final ips = [
        for (final address in await systemLookup(host)) address.address,
      ];
      if (ips.isNotEmpty) {
        _cache[cacheKey] = _CacheEntry(ips, DateTime.now(), ttl: _shortTtl);
      }
      return ips;
    } catch (e) {
      _log('System resolver failed for $host: $e', isError: true);
      return [];
    }
  }

  /// Resolve using specific provider via hostname; null when the provider
  /// gave no answer at all (an error, or its circuit is open).
  static Future<List<String>?> _resolveFromProvider(
    String host,
    DoHProvider provider, {
    String recordType = 'A',
  }) async {
    // Check circuit breaker
    final stats = _getProviderStats(provider.id);
    if (!stats.shouldRetry()) {
      _log('Provider ${provider.name} circuit breaker is open', isError: true);
      return null;
    }

    try {
      final directResult = await providerQuery(host, provider, recordType);
      if (directResult.isNotEmpty) {
        _log('Resolved $host via ${provider.name} (hostname mode)');
        stats.successCount++;
      }
      // It answers again: a failure a while ago no longer counts, or the
      // next single one would open the circuit at once.
      stats
        ..failureCount = 0
        ..isCircuitOpen = false;
      return directResult;
    } catch (e) {
      _log('Hostname mode failed for ${provider.name}: $e');
      stats.failureCount++;
      stats.lastFailure = DateTime.now();
      if (stats.failureCount >= 3) {
        stats.isCircuitOpen = true;
        _log('Circuit breaker opened for ${provider.name}', isError: true);
      }
    }

    return null;
  }

  /// Long-lived clients per provider so DoH lookups reuse connections instead
  /// of paying a fresh TLS handshake per DNS query.
  static final Map<String, HttpClient> _hostnameClients = {};

  static HttpClient _hostnameClientFor(DoHProvider provider) =>
      _hostnameClients.putIfAbsent(
        provider.url,
        () => HttpClient()..connectionTimeout = _requestTimeout,
      );

  /// Query DoH by provider hostname (relies on platform DNS for provider host)
  ///
  /// In the RFC 8484 wire format, the one every DoH server speaks. The JSON
  /// queries this sent are Cloudflare's and Google's own dialect: Mullvad,
  /// Quad9 and most other presets refused them, so every lookup went to the
  /// system resolver, the one DoH was chosen to avoid.
  static Future<List<String>> _queryDoHViaHostname(
    String targetHost,
    DoHProvider provider,
    String recordType,
  ) async {
    final uri = Uri.parse(provider.url);
    final client = _hostnameClientFor(provider);
    // ID 0, as RFC 8484 asks, so caches along the way can share answers.
    final query = buildDnsQuery(
      targetHost,
      type: recordType == 'AAAA' ? 28 : 1,
      id: 0,
    );

    final request = await client.getUrl(
      Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.port,
        path: uri.path,
        query: 'dns=${base64Url.encode(query).replaceAll('=', '')}',
      ),
    );

    request.headers.set('Accept', 'application/dns-message');
    request.headers.set('User-Agent', 'Mangayomi/1.0');

    final response = await request.close().timeout(_requestTimeout);

    if (response.statusCode == 200) {
      final body = await response
          .fold(BytesBuilder(copy: false), (bytes, chunk) => bytes..add(chunk))
          .timeout(_requestTimeout);
      final answer = parseDnsResponse(body.takeBytes(), id: 0);
      if (answer == null) {
        throw const FormatException('Not the answer to the DNS query');
      }
      _log(
        'Parsed ${answer.addresses.length} record(s) with TTL ${answer.ttl}',
      );
      return answer.addresses;
    }

    // An error status is no answer about the host: thrown, so it counts as
    // the provider failing instead of as a name with no address.
    throw HttpException(
      'HTTP ${response.statusCode} from hostname (${provider.name})',
      uri: uri,
    );
  }

  /// Rate limiting: check if request is allowed
  static bool _checkRateLimit(String host) {
    final now = DateTime.now();
    final cutoffTime = now.subtract(Duration(seconds: 1));

    // Get or create request history for this host
    _requestHistory[host] ??= [];
    final history = _requestHistory[host]!;

    // Remove old entries outside 1-second window
    history.removeWhere((t) => t.isBefore(cutoffTime));

    // Check if limit exceeded
    if (history.length >= _maxRequestsPerSecond) {
      return false;
    }

    // Record new request
    history.add(now);
    return true;
  }

  /// Get or create provider stats
  static _ProviderStats _getProviderStats(int providerId) {
    return _providerStats.putIfAbsent(providerId, () => _ProviderStats());
  }

  static void _log(String message, {bool isError = false}) {
    final timestamp = DateTime.now().toIso8601String();
    if (kDebugMode) {
      if (isError) {
        print('❌ [$timestamp] DoH: $message');
      } else {
        // ignore: avoid_print
        print('✓ [$timestamp] DoH: $message');
      }
    }
  }
}
