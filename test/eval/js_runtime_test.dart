import 'dart:async';

import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:flutter_qjs/quickjs/ffi.dart' show runtimeOpaques;
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/javascript/js_runtime.dart';

/// Counts how often the engine is asked to run its queued jobs.
class _CountingRuntime extends FlutterJsPlatformEmpty {
  int pendingJobRuns = 0;

  @override
  int executePendingJob() => pendingJobRuns++;
}

void main() {
  group('waiting for a promise', () {
    test('gives back what it resolved to', () async {
      final runtime = _CountingRuntime();
      final value = Future<dynamic>.value('{"a":1}');

      final settled = await settleJsPromise(
        runtime,
        JsEvalResult('$value', value),
      );

      expect(settled.stringResult, '{"a":1}');
    });

    // flutter_qjs's handlePromise stopped polling only on success, so every
    // failed extension call left a 20 ms loop running for good.
    test('stops running jobs once it rejects', () async {
      final runtime = _CountingRuntime();
      final value = Future<dynamic>.delayed(
        const Duration(milliseconds: 50),
        () => throw Exception('boom'),
      );

      await expectLater(
        settleJsPromise(runtime, JsEvalResult('$value', value)),
        throwsA(isA<Exception>()),
      );
      expect(runtime.pendingJobRuns, greaterThan(0));
      final afterRejection = runtime.pendingJobRuns;
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(runtime.pendingJobRuns, afterRejection);
    });
  });

  group('a disposed engine', () {
    test('lets go of its channel handlers', () {
      final runtime = newExtensionJsRuntime();
      runtime.onMessage('ping', (dynamic args) => 'pong');
      final id = runtime.getEngineInstanceId();
      expect(JavascriptRuntime.channelFunctionsRegistered, contains(id));

      runtime.dispose();

      expect(JavascriptRuntime.channelFunctionsRegistered, isNot(contains(id)));
    });

    // flutter_qjs reports the handles its own helpers keep as a leak, with a
    // stack trace, and LNReader workers forward every print to the app's log.
    test('frees itself without printing', () {
      final printed = <String>[];
      final runtime = newExtensionJsRuntime();

      runZoned(
        runtime.dispose,
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => printed.add(line),
        ),
      );

      expect(printed, isEmpty);
    });

    // flutter_qjs runs a timeout through evaluate(), which builds a new,
    // never freed engine when the old one is already closed.
    test('is not rebuilt by a timeout that fires later', () async {
      final runtime = newExtensionJsRuntime();
      runtime.evaluate('setTimeout(() => {}, 10);');
      runtime.dispose();
      final engines = runtimeOpaques.length;

      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(runtimeOpaques.length, engines);
      expect(runtime.evaluate('1 + 1').isError, isTrue);
    });

    // Handing the answer to the freed engine threw "JSValue released" as an
    // uncaught error, which fails this test.
    test('ignores a bridge call that answers after it', () async {
      final answer = Completer<String>();
      final runtime = newExtensionJsRuntime();
      runtime.onMessage('slow', (dynamic args) => answer.future);
      runtime.evaluate('sendMessage("slow", "[]").then(() => {});');
      runtime.dispose();

      answer.complete('late');
      await pumpEventQueue();
    });
  });
}
