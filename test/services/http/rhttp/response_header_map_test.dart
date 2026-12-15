import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/rhttp/src/model/request.dart';
import 'package:mangayomi/services/http/rhttp/src/model/response.dart';
import 'package:mangayomi/src/rust/api/rhttp/http.dart' as rust;

void main() {
  HttpResponse respond(List<(String, String)> headers) => HttpStreamResponse(
    request: HttpRequest(
      client: null,
      settings: null,
      method: rust.HttpMethod.get_,
      url: 'https://source.example/login',
      query: null,
      headers: null,
      body: null,
      cancelToken: null,
    ),
    version: HttpVersion.http1_1,
    statusCode: 200,
    headers: headers,
    body: const Stream.empty(),
  );

  test('keeps every value of a repeated header, joined with commas', () {
    final map = respond([
      ('set-cookie', 'sid=1; Path=/'),
      ('content-type', 'text/html'),
      ('set-cookie', '__puus=abc; HttpOnly'),
    ]).headerMap;

    expect(map, {
      'set-cookie': 'sid=1; Path=/,__puus=abc; HttpOnly',
      'content-type': 'text/html',
    });
  });
}
