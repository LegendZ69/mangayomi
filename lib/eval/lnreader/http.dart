import 'dart:convert';
import 'dart:io';

import 'package:d4rt/d4rt.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/eval/http_response_extensions.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:http/http.dart' as http;

class JsHttpClient {
  late JavascriptRuntime runtime;
  JsHttpClient(this.runtime);

  void init() {
    InterceptedClient client() {
      return MClient.init();
    }

    runtime.onMessage('http_head', (dynamic args) async {
      return await _toHttpResponse(client(), "HEAD", args);
    });
    runtime.onMessage('http_get', (dynamic args) async {
      return await _toHttpResponse(client(), "GET", args);
    });
    runtime.onMessage('http_post', (dynamic args) async {
      return await _toHttpResponse(client(), "POST", args);
    });
    runtime.onMessage('http_put', (dynamic args) async {
      return await _toHttpResponse(client(), "PUT", args);
    });
    runtime.onMessage('http_delete', (dynamic args) async {
      return await _toHttpResponse(client(), "DELETE", args);
    });
    runtime.onMessage('http_patch', (dynamic args) async {
      return await _toHttpResponse(client(), "PATCH", args);
    });
    runtime.evaluate('''
class Response {
  constructor(url, result) {
    this.url = url;
    this.response = JSON.parse(result);
  }
  get status() {
    return this.response.statusCode;
  }
  get statusText() {
    return this.response.reasonPhrase;
  }
  get ok() {
    return this.status >= 200 && this.status <= 299;
  }
  get redirected() {
    return this.response.isRedirect;
  }
  get headers() {
    return this.response.headers;
  }
  get body() {
    return this.response.body;
  }
  json() {
    const val = JSON.parse(this.body);
    return new Promise(function(resolve, reject) {
      resolve(val);
    });
  }
  text() {
    const val = this.body;
    return new Promise(function(resolve, reject) {
      resolve(val);
    });
  }
}

async function fetchApi(url, init) {
  const method = init?.method ? init.method.toLowerCase() : "get";
  let headers = init?.headers;
  let body = init?.body;
  // fetch sends URLSearchParams as a form. Serialised as an object, it
  // reached the client as a map it could not send.
  if (typeof URLSearchParams !== "undefined" && body instanceof URLSearchParams) {
    body = body.toString();
    if (!Object.keys(headers ?? {}).some(k => k.toLowerCase() === "content-type")) {
      headers = { ...headers, "Content-Type": "application/x-www-form-urlencoded;charset=UTF-8" };
    }
  }
  const result = await sendMessage(
    "http_" + method,
    JSON.stringify([url, headers, body])
  );
  return new Response(url, result);
}

async function fetchText(url, init, encoding) {
  const res = await fetchApi(url, init);
  return await res.text();
}
''');
  }
}

Future<String> _toHttpResponse(Client client, String method, List args) async {
  final url = args[0] as String;
  final headers = (args[1] as Map?)?.toMapStringString ?? {};
  final body = args.length >= 3
      ? args[2] is List
            ? args[2] as List
            : args[2] is String
            ? args[2] as String
            : (args[2] as Map?)?.toMapStringDynamic
      : null;
  var request = http.Request(method, Uri.parse(url));
  request.headers.addAll(headers);
  if ((request.headers[HttpHeaders.contentTypeHeader]?.contains(
        "application/json",
      )) ??
      false) {
    // A fetch body is already the text to send (plugins JSON.stringify it):
    // encoding it again sent a JSON string literal instead of the object.
    // A GET (or a POST without a body) would otherwise go out carrying the
    // four bytes "null", which CDNs and strict APIs refuse.
    if (body != null) request.body = body is String ? body : json.encode(body);
    request.headers.addAll(headers);
    http.StreamedResponse response = await client.send(request);
    final res = Response(
      "",
      response.statusCode,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
    Map<String, dynamic> resMap = res.toJson();
    resMap["body"] = await response.stream.bytesToString();
    return jsonEncode(resMap);
  }
  String? formData;
  if (body is Map && body.containsKey("_data")) {
    formData = (body.get("_data") as List<dynamic>)
        .map(
          (e) =>
              "${Uri.encodeQueryComponent(e[0])}"
              "=${Uri.encodeQueryComponent(e[1])}",
        )
        .join("&");
    headers["content-type"] =
        "application/x-www-form-urlencoded; charset=UTF-8";
  }
  // A map is sent as form fields, which must all be strings: {page: 2} threw
  // in the client's cast before the request left.
  final formBody = formData ?? (body is Map ? body.toMapStringString : body);
  final future = switch (method) {
    "HEAD" => client.head(Uri.parse(url), headers: headers),
    "GET" => client.get(Uri.parse(url), headers: headers),
    "POST" => client.post(Uri.parse(url), headers: headers, body: formBody),
    "PUT" => client.put(Uri.parse(url), headers: headers, body: formBody),
    "DELETE" => client.delete(Uri.parse(url), headers: headers, body: formBody),
    _ => client.patch(Uri.parse(url), headers: headers, body: formBody),
  };
  return jsonEncode((await future).toJson());
}
