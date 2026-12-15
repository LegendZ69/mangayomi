import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/models/proto/mihon_extension_store.pb.dart';
import 'package:mangayomi/services/extension_store_service.dart';

void main() {
  test(
    'a protobuf index with a JSON extension list keeps each source id',
    () async {
      final index = NetworkExtensionStore(
        name: 'Mock Repo',
        extensionListUrl: 'extensions.json',
      ).writeToBuffer();
      final list = jsonEncode({
        'extensions': [
          {
            'name': 'Tachiyomi: One',
            'packageName': 'eu.kanade.tachiyomi.extension.en.one',
            'versionName': '1.4.1',
            'resources': {'apkUrl': 'apk/one.apk', 'iconUrl': 'icon/one.png'},
            'sources': [
              // Protobuf's JSON mapping writes an int64 as a string...
              {'id': '1234567890123456789', 'name': 'One', 'language': 'en'},
            ],
          },
          {
            'name': 'Tachiyomi: Two',
            'packageName': 'eu.kanade.tachiyomi.extension.en.two',
            'versionName': '1.4.2',
            'resources': {'apkUrl': 'apk/two.apk', 'iconUrl': 'icon/two.png'},
            'sources': [
              // ...and a hand-written list may use a number.
              {'id': 42, 'name': 'Two', 'language': 'en'},
            ],
          },
        ],
      });
      final client = InterceptedClient.build(
        client: MockClient((request) async {
          if (request.url.path.endsWith('index.pb')) {
            return http.Response.bytes(index, 200);
          }
          return http.Response(list, 200);
        }),
        interceptors: [],
      );

      final result = await ExtensionStoreService.fetchStore(
        'https://example.com/repo/index.pb',
        client,
      );

      expect(result, isNotNull);
      expect(result!.sources.map((s) => s.id), [
        'mihon-1234567890123456789'.hashCode,
        'mihon-42'.hashCode,
      ]);
    },
  );
}
