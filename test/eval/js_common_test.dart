import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/js_common.dart';
import 'package:mangayomi/utils/log/log.dart';

void main() {
  late JavascriptRuntime runtime;

  setUp(() {
    runtime = getJavascriptRuntime();
    registerJsCommon(runtime);
  });

  test('logging never throws into the extension', () async {
    final logged = <String>[];
    final subscription = Logger.logStreamController.stream.listen(
      (log) => logged.add(log.$2),
    );
    addTearDown(subscription.cancel);
    // Each of these threw a TypeError and aborted whatever call it was in.
    final result = runtime.evaluate('''
      console.log(undefined);
      console.log();
      console.info(1, {a: 1});
      console.debug("x");
      console.trace("x");
      const cyclic = {};
      cyclic.self = cyclic;
      console.log(cyclic);
      console.error(new Error("boom"));
      "done"
    ''');
    expect(result.isError, isFalse, reason: result.stringResult);
    expect(result.stringResult, 'done');

    // The stream delivers after the current microtasks.
    await Future<void>.delayed(Duration.zero);
    expect(logged, containsAll(['undefined', '1 {"a":1}', '[object Object]']));
    expect(logged.last, contains('boom'));
  });

  test('setTimeout with a fractional delay still fires', () async {
    // flutter_qjs dropped a non-int delay silently and the promise never
    // settled.
    final evaluated = await runtime.evaluateAsync('''
      (async () => {
        await new Promise((resolve) => setTimeout(resolve, 10.5));
        const extra = await new Promise(
          (resolve) => setTimeout((a, b) => resolve(a + b), "5", "o", "k")
        );
        return extra;
      })()
    ''');
    final result = await runtime.handlePromise(
      evaluated,
      timeout: const Duration(seconds: 2),
    );
    expect(result.isError, isFalse, reason: result.stringResult);
    expect(result.stringResult, 'ok');
  });
}
