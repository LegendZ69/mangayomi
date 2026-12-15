import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/http/rhttp/src/model/settings.dart';

/// Stands in for the native client, which needs the Rust library.
class _NativeClient extends http.BaseClient {
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (closed) throw http.ClientException('disposed', request.url);
    return http.StreamedResponse(const Stream.empty(), 204);
  }

  @override
  void close() => closed = true;
}

void main() {
  final created = <_NativeClient>[];
  final createdWith = <ClientSettings>[];
  final previousFactory = MClient.rhttpClientFactory;

  setUp(() {
    created.clear();
    createdWith.clear();
    MClient.rhttpPool.clear();
    MClient.rhttpClientFactory = (settings) {
      final client = _NativeClient();
      created.add(client);
      createdWith.add(settings);
      return client;
    };
  });

  tearDown(() {
    MClient.rhttpClientFactory = previousFactory;
    MClient.rhttpPool.clear();
    customDns = null;
  });

  group('rhttpPoolKey', () {
    test('is equal for settings built from the same options', () {
      ClientSettings build() => const ClientSettings(
        throwOnStatusCode: false,
        timeout: Duration(seconds: 5),
        timeoutSettings: TimeoutSettings(connectTimeout: Duration(seconds: 3)),
        proxySettings: ProxySettings.noProxy(),
        tlsSettings: TlsSettings(verifyCertificates: false),
      ).copyWith();

      expect(identical(build(), build()), isFalse);
      expect(MClient.rhttpPoolKey(build()), MClient.rhttpPoolKey(build()));
      expect(
        MClient.rhttpPoolKey(build()).hashCode,
        MClient.rhttpPoolKey(build()).hashCode,
      );
    });

    test('differs when an option that configures the client differs', () {
      final base = MClient.rhttpPoolKey(const ClientSettings());
      for (final other in const [
        ClientSettings(timeout: Duration(seconds: 5)),
        ClientSettings(throwOnStatusCode: false),
        ClientSettings(proxySettings: ProxySettings.noProxy()),
        ClientSettings(redirectSettings: RedirectSettings.limited(3)),
        ClientSettings(tlsSettings: TlsSettings(verifyCertificates: false)),
        ClientSettings(
          timeoutSettings: TimeoutSettings(
            connectTimeout: Duration(seconds: 3),
          ),
        ),
      ]) {
        expect(MClient.rhttpPoolKey(other), isNot(base));
      }
    });
  });

  group('MClient.httpClient', () {
    test('reuses one native client for the same options', () {
      final first = MClient.httpClient();
      final second = MClient.httpClient();

      expect(identical(first, second), isTrue);
      expect(created, hasLength(1));
      expect(MClient.rhttpPool, hasLength(1));

      final timed = MClient.httpClient(reqcopyWith: {'timeout': 5});
      expect(
        identical(timed, MClient.httpClient(reqcopyWith: {'timeout': 5})),
        isTrue,
      );
      expect(identical(timed, first), isFalse);
      expect(created, hasLength(2));
    });

    test('keeps the shared client alive when one caller closes it', () async {
      MClient.httpClient().close();

      expect(created.single.closed, isFalse);
      final response = await MClient.httpClient().get(
        Uri.parse('https://source.example/'),
      );
      expect(response.statusCode, 204);
    });
  });

  group('MClient.init', () {
    test('does not build a native client per call', () {
      for (var i = 0; i < 20; i++) {
        MClient.init();
      }

      expect(created, hasLength(1));
    });

    test('shares one client while a custom DNS server is set', () {
      customDns = ' 9.9.9.9 ';
      for (var i = 0; i < 20; i++) {
        MClient.init();
      }
      expect(created, hasLength(1));

      // Another server is another resolver, hence another client.
      customDns = '1.1.1.1';
      MClient.init();
      MClient.init();
      expect(created, hasLength(2));
    });

    test('keeps the defaults and the extension options with a DNS server', () {
      customDns = '9.9.9.9';
      MClient.init(reqcopyWith: {'timeout': 5, 'noProxy': true});

      final settings = createdWith.single;
      expect(settings.dnsSettings, isNotNull);
      expect(settings.throwOnStatusCode, isFalse);
      expect(settings.timeout, const Duration(seconds: 5));
      expect(settings.proxySettings, isA<NoProxy>());
      // As these clients always did: see the note in MClient.httpClient.
      expect(settings.tlsSettings?.verifyCertificates, isTrue);
    });

    test('an extension can still turn certificate checks off with a DNS '
        'server', () {
      customDns = '9.9.9.9';
      MClient.init(reqcopyWith: {'verifyCertificates': false});

      expect(createdWith.single.tlsSettings?.verifyCertificates, isFalse);
    });
  });

  test('the Dart client still serves callers that ask for it', () {
    final client = MClient.httpClient(reqcopyWith: {'useDartHttpClient': true});

    expect(identical(client, MClient.defaultClient), isTrue);
    expect(created, isEmpty);
  });
}
