import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/eval/mihon/service.dart';

import 'fixture_service.dart';

void main() {
  test('a generic bridge 403 keeps its actual error', () {
    final response = http.Response(
      '{"error":"HTTP error 403","code":403}',
      403,
    );

    expect(
      () => hasError(response),
      throwsA(
        allOf(
          contains('HTTP error 403'),
          contains('statusCode: 403'),
          isNot(contains('Cloudflare')),
        ),
      ),
    );
  });

  // A cleared address is kept as "" (not set) and an old one may be a bare
  // "http://"; both used to post to "/dalvik" or "http:///dalvik" and fail
  // with a raw ClientException.
  for (final address in ['', 'http://', 'http://:8080']) {
    test('an extension server address of "$address" is reported as not set '
        'and nothing is posted', () async {
      final service = FixtureMihonService((_) => const {});
      addTearDown(service.client.close);
      service.androidProxyServer = address;

      await expectLater(
        service.getPopular(1),
        throwsA(contains('Extension Server')),
      );
      expect(service.requests, isEmpty);
    });
  }
}
