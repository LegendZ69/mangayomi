import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/services/sync/sync_api_client.dart';

void main() {
  test('a sync request that never answers fails instead of waiting', () {
    // A connection dropped without a reset: the answer never comes.
    final never = MockClient((_) => Completer<http.Response>().future);
    final client = SyncApiClient(
      never,
      syncTimeout: const Duration(milliseconds: 50),
    );

    expect(
      client.postSync('https://sync.example', 'token', {'since': 0}),
      throwsA(isA<TimeoutException>()),
    );
  });
}
