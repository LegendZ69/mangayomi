import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:mangayomi/eval/http_response_extensions.dart';

/// The JS bridges hand an extension only the decoded body, never the bytes,
/// so a wrong guess at the charset can't be undone on the other side.
void main() {
  const text = '“café” 日本語';

  String bodyOf(List<int> bytes, Map<String, String> headers) =>
      Response.bytes(bytes, 200, headers: headers).toJson()['body'] as String;

  test('a UTF-8 page that names no charset reads as UTF-8', () {
    // package:http's own `body` falls back to Latin-1 here.
    expect(bodyOf(utf8.encode(text), {'content-type': 'text/html'}), text);
    expect(bodyOf(utf8.encode(text), {}), text);
  });

  test('a charset the header names still wins', () {
    const latin = 'café';
    expect(
      bodyOf(latin1.encode(latin), {
        'content-type': 'text/html; charset=ISO-8859-1',
      }),
      latin,
    );
    expect(
      bodyOf(utf8.encode(text), {'Content-Type': 'text/html; charset="utf-8"'}),
      text,
    );
  });

  test('bytes that are not UTF-8 and name no charset fall back to Latin-1', () {
    expect(
      bodyOf(latin1.encode('café'), {'content-type': 'text/html'}),
      'café',
    );
  });

  test('a charset Dart does not know falls back the same way', () {
    expect(
      bodyOf(utf8.encode(text), {'content-type': 'text/html; charset=gbk'}),
      text,
    );
  });
}
