import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/external_browser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_web_auth_2');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  void answerWith(Future<Object?> Function(MethodCall) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  test('a login the user cancels ends with null, not an error', () async {
    answerWith((call) async {
      if (call.method == 'authenticate') {
        throw PlatformException(code: 'CANCELED', message: 'User canceled');
      }
      return null;
    });
    final uri = await ExternalBrowser.openOAuth(
      'https://example.org/authorize',
      port: 43824,
      callbackUrlScheme: 'mangayomi',
    );
    expect(uri, isNull);
  }, skip: Platform.isLinux ? 'Linux logs in through a loopback server' : null);

  test('any other platform failure still reaches the caller', () async {
    answerWith((call) async {
      if (call.method == 'authenticate') {
        throw PlatformException(code: 'EUNKNOWN', message: 'broken');
      }
      return null;
    });
    await expectLater(
      ExternalBrowser.openOAuth(
        'https://example.org/authorize',
        port: 43824,
        callbackUrlScheme: 'mangayomi',
      ),
      throwsA(isA<PlatformException>()),
    );
  }, skip: Platform.isLinux ? 'Linux logs in through a loopback server' : null);

  test('the callback comes back as the login result', () async {
    answerWith((call) async {
      if (call.method != 'authenticate') return null;
      return 'mangayomi://callback?code=abc';
    });
    final uri = await ExternalBrowser.openOAuth(
      'https://example.org/authorize',
      port: 43824,
      callbackUrlScheme: 'mangayomi',
    );
    expect(uri?.queryParameters['code'], 'abc');
  }, skip: Platform.isLinux ? 'Linux logs in through a loopback server' : null);
}
