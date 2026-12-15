import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/extractors.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';

/// The JS glue stringified an extractor's headers before stringifying the
/// message, so Dart got a String and its Map cast threw: any source passing
/// headers (or null) to sendVid, YourUpload or Mp4Upload lost those videos.
void main() {
  test('the JS glue sends headers as an object', () async {
    final runtime = getJavascriptRuntime();
    final received = <String, dynamic>{};
    // Registered first, so these win over the real handlers init() adds.
    for (final channel in [
      'sendVidExtractor',
      'yourUploadExtractor',
      'mp4UploadExtractor',
    ]) {
      runtime.onMessage(channel, (dynamic args) {
        received[channel] = args[1];
        return '[]';
      });
    }
    JsVideosExtractors(runtime).init();

    final evaluated = await runtime.evaluateAsync('''
      (async () => {
        const headers = {"Referer": "https://example.test/"};
        await sendVidExtractor("u", headers, "");
        await yourUploadExtractor("u", headers, "n", "");
        await mp4UploadExtractor("u", headers, "", "");
        return "ok";
      })()
    ''');
    final result = await runtime.handlePromise(evaluated);
    expect(result.isError, isFalse, reason: result.stringResult);

    expect(received, hasLength(3));
    for (final headers in received.values) {
      expect(headers, {'Referer': 'https://example.test/'});
    }
  });

  group('the headers a handler passes on', () {
    test('a map becomes JSON MBridge decodes', () {
      final arg = extractorHeadersArg({'Referer': 'r', 'X-Page': 2});
      expect(MBridge.decodeHeaders(arg), {'Referer': 'r', 'X-Page': '2'});
    });

    test('a JSON string a source built itself passes through', () {
      final arg = extractorHeadersArg('{"Referer":"r"}');
      expect(MBridge.decodeHeaders(arg), {'Referer': 'r'});
    });

    test('nothing, in any spelling, is no headers', () {
      for (final none in [null, '', 'null']) {
        expect(extractorHeadersArg(none), isNull);
        expect(MBridge.decodeHeaders(extractorHeadersArg(none)), isEmpty);
      }
    });
  });
}
