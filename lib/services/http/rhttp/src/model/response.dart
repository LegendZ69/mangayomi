import 'dart:typed_data';

import 'package:mangayomi/services/http/rhttp/src/model/request.dart';
import 'package:mangayomi/src/rust/api/rhttp/http.dart' as rust;

sealed class HttpResponse {
  final HttpRequest request;
  final HttpVersion version;
  final int statusCode;
  final List<(String, String)> headers;

  /// Repeated headers joined with commas, as package:http's BaseResponse
  /// documents and IOClient does: a plain map kept only the last one, so all
  /// but the last Set-Cookie of a response were lost.
  Map<String, String> get headerMap {
    final map = <String, String>{};
    for (final (name, value) in headers) {
      map.update(name, (joined) => '$joined,$value', ifAbsent: () => value);
    }
    return map;
  }

  const HttpResponse({
    required this.request,
    required this.version,
    required this.statusCode,
    required this.headers,
  });
}

class HttpBytesResponse extends HttpResponse {
  final Uint8List body;

  const HttpBytesResponse({
    required super.request,
    required super.version,
    required super.statusCode,
    required super.headers,
    required this.body,
  });

  @override
  String toString() {
    return 'HttpBytesResponse(${version.name}, status: $statusCode)';
  }
}

class HttpStreamResponse extends HttpResponse {
  final Stream<Uint8List> body;

  const HttpStreamResponse({
    required super.request,
    required super.version,
    required super.statusCode,
    required super.headers,
    required this.body,
  });

  @override
  String toString() {
    return 'HttpStreamResponse(${version.name}, status: $statusCode)';
  }
}

enum HttpVersion { http09, http1_0, http1_1, other }

HttpResponse parseHttpResponse(
  HttpRequest request,
  rust.HttpResponse response, {
  Stream<Uint8List>? bodyStream,
}) {
  assert(
    (response.body is rust.HttpResponseBody_Stream && bodyStream != null) ||
        (response.body is! rust.HttpResponseBody_Stream && bodyStream == null),
  );

  return HttpStreamResponse(
    request: request,
    version: parseHttpVersion(response.version),
    statusCode: response.statusCode,
    headers: response.headers,
    body: bodyStream!,
  );
}

HttpVersion parseHttpVersion(rust.HttpVersion version) {
  return switch (version) {
    rust.HttpVersion.http09 => HttpVersion.http09,
    rust.HttpVersion.http10 => HttpVersion.http1_0,
    rust.HttpVersion.http11 => HttpVersion.http1_1,
    rust.HttpVersion.other => HttpVersion.other,
  };
}
