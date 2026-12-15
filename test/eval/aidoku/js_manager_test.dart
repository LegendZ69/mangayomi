import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/aidoku/src/interpreter/js_manager.dart';
import 'package:mangayomi/src/rust/aidoku_wasm/host_js.dart' as rust_js;

/// A source's JsContext eval_async answered "Instance of 'Future<dynamic>'"
/// for any promise: the runtime only evaluated it, and nothing ran the job
/// queue that settles it.
void main() {
  late AidokuJsManager manager;

  setUp(() {
    manager = AidokuJsManager();
    addTearDown(manager.dispose);
  });

  Future<rust_js.AidokuJsResponse> evaluateAsync(String script) =>
      manager.handleJsRequest(
        rust_js.AidokuJsRequest(
          contextId: 1,
          action: rust_js.AidokuJsAction.evaluateAsync,
          script: script,
        ),
      );

  test('answers what a promise resolves to', () async {
    final res = await evaluateAsync(
      '(async () => { await null; return 40 + 2; })()',
    );

    expect(res.error, isNull);
    expect(res.success, isTrue);
    expect(res.result, '42');
  });

  test('answers a plain value as it is', () async {
    final res = await evaluateAsync('"token"');

    expect(res.success, isTrue);
    expect(res.result, 'token');
  });

  test('reports a rejected promise as an error', () async {
    final res = await evaluateAsync('Promise.reject(new Error("no token"))');

    expect(res.success, isFalse);
    expect(res.error, contains('no token'));
  });
}
