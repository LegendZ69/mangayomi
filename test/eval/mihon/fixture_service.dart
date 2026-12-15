import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/eval/mihon/service.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/http/m_client.dart';

/// A [MihonExtensionService] whose extension server is [answer]: the real
/// request building and response mapping run, without cookies, a database, a
/// running extension server, or any public source.
class FixtureMihonService extends MihonExtensionService {
  late final InterceptedClient _fixtureClient;

  /// Every body posted to the server, in order.
  final requests = <Map<String, dynamic>>[];

  @override
  InterceptedClient get client => _fixtureClient;

  FixtureMihonService(
    Object? Function(Map<String, dynamic> body) answer, {
    ItemType itemType = ItemType.manga,
  }) : super(
         Source(
           id: 1,
           name: 'Fixture',
           lang: 'en',
           baseUrl: 'https://example.org',
           itemType: itemType,
         ),
         'https://bridge.example.org',
       ) {
    // With no port the service starts the app's WebView server before it
    // posts, which binds a real socket and leaves it open. Any port keeps
    // that out of the test; nothing here connects to it.
    if (cfPort == 0) cfPort = 1;
    _fixtureClient = InterceptedClient.build(
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        return http.Response(jsonEncode(answer(body)), 200);
      }),
      interceptors: [],
    );
  }

  @override
  Map<String, String> getCookie() => {};
}
