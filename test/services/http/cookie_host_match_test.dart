import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/services/http/m_client.dart';

void main() {
  final saved = [MCookie(host: 'x.com', cookie: 'cf_clearance=abc; sid=1')];

  Map<String, String> cookiesFor(String url, [List<MCookie>? cookies]) =>
      MClient.getCookiesPref(url, cookiesList: cookies ?? saved);

  group('stored cookies', () {
    test('go to the host they were saved for and its subdomains', () {
      const header = {HttpHeaders.cookieHeader: 'cf_clearance=abc; sid=1'};
      expect(cookiesFor('https://x.com/a'), header);
      expect(cookiesFor('https://api.x.com/a'), header);
    });

    test('saved under a subdomain still reach the bare domain', () {
      expect(
        cookiesFor('https://example.com/list', [
          MCookie(host: 'www.example.com', cookie: 'cf_clearance=abc'),
        ]),
        {HttpHeaders.cookieHeader: 'cf_clearance=abc'},
      );
    });

    test('are not sent to a host that merely contains the saved name', () {
      expect(cookiesFor('https://dropbox.com/a.jpg'), isEmpty);
      expect(cookiesFor('https://netflix.com/a.jpg'), isEmpty);
      expect(cookiesFor('https://x.com.attacker.net/a.jpg'), isEmpty);
    });
  });

  test('saving cookies for a host leaves look-alike hosts their own', () {
    final kept = MClient.removeCookiesForHost([
      MCookie(host: 'x.com', cookie: 'a=1'),
      MCookie(host: 'www.dropbox.com', cookie: 'b=2'),
    ], 'dropbox.com');

    expect(kept.map((cookie) => cookie.host), ['x.com']);
    expect(
      MClient.removeCookiesForHost([
        MCookie(host: 'x.com', cookie: 'a=1'),
      ], 'dropbox.com'),
      hasLength(1),
    );
  });
}
