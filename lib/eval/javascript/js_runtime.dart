import 'dart:async';

import 'package:flutter_qjs/flutter_qjs.dart';

/// How often a pending promise lets the engine run its queued jobs, as
/// flutter_qjs's own `handlePromise` does.
const _pendingJobInterval = Duration(milliseconds: 20);

/// A QuickJS engine for an extension, Mangayomi JS source or LNReader plugin,
/// that can be freed for good.
///
/// Extension services make one engine per call, so an engine nobody frees is
/// leaked native memory with the whole extension compiled into it. Freeing a
/// flutter_qjs engine has two traps, both closed here:
/// - its `setTimeout` fires from a Dart timer that calls `evaluate`, and
///   `evaluate` silently builds a new engine once the old one is closed;
/// - a bridge call still running when the engine is freed hands its answer to
///   released values, which throws "JSValue released" as an uncaught error.
JavascriptRuntime newExtensionJsRuntime({int stackSize = 1024 * 1024}) =>
    _ExtensionJsRuntime(stackSize: stackSize)..enableHandlePromises();

class _ExtensionJsRuntime extends QuickJsRuntime2 {
  _ExtensionJsRuntime({super.stackSize});

  bool _disposed = false;

  @override
  JsEvalResult evaluate(
    String command, {
    String? name,
    int? evalFlags,
    String? sourceUrl,
  }) {
    if (_disposed) {
      return JsEvalResult(
        'InternalError: the engine was disposed',
        null,
        isError: true,
      );
    }
    return super.evaluate(
      command,
      name: name,
      evalFlags: evalFlags,
      sourceUrl: sourceUrl,
    );
  }

  @override
  bool setupBridge(String channelName, void Function(dynamic args) fn) {
    // onMessage hands over handlers that answer, typed here as void.
    final handler = fn as dynamic;
    dynamic guarded(dynamic args) {
      final result = handler(args);
      if (result is! Future) return result;
      // An answer that arrives after dispose() is dropped: nothing is left to
      // give it to.
      final answer = Completer<dynamic>();
      result.then(
        (value) {
          if (!_disposed) answer.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!_disposed) answer.completeError(error, stack);
        },
      );
      return answer.future;
    }

    return super.setupBridge(channelName, guarded);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      // flutter_qjs frees every value it still holds, then prints each one
      // with a stack trace as a "reference leak": its own helpers keep a few
      // for good. Once per extension call, that reached the app's log.
      runZoned(
        super.dispose,
        zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}),
      );
    } finally {
      // The channel handlers close over the service and its source code, and
      // this static map would keep them alive after the engine is gone.
      JavascriptRuntime.channelFunctionsRegistered.remove(
        getEngineInstanceId(),
      );
    }
  }
}

/// Waits for the promise [value] holds, running the engine's queued jobs
/// meanwhile, and gives back what it resolved to. A rejection is thrown.
///
/// flutter_qjs's `handlePromise` stops its polling only when the promise
/// resolves: after a rejection it kept waking every 20 ms for the life of the
/// isolate, one more loop for every failed extension call.
Future<JsEvalResult> settleJsPromise(
  JavascriptRuntime runtime,
  JsEvalResult value,
) async {
  final pending = value.rawResult;
  if (pending is! Future) return runtime.handlePromise(value);
  final jobs = Timer.periodic(
    _pendingJobInterval,
    (_) => runtime.executePendingJob(),
  );
  try {
    final resolved = await pending;
    return JsEvalResult('$resolved', pending);
  } finally {
    jobs.cancel();
  }
}
