import 'package:flutter/foundation.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:mangayomi/utils/log/log.dart';

/// What every extension runtime gets, Mangayomi and LNReader alike: console
/// output routed to the app log, and the Kotlin-style substring helpers.
void registerJsCommon(JavascriptRuntime runtime) {
  runtime.onMessage('log', (dynamic args) {
    if (kDebugMode || useLogger) {
      // ignore: avoid_print
      print("LoggerLevel.warning:${args[0]}");
      Logger.add(LoggerLevel.warning, "${args[0]}");
    }
    return null;
  });

  runtime.evaluate('''
// One formatter for every level. The old one-argument versions threw on
// console.log(undefined) or a cyclic object, aborting the call that only
// meant to log; flutter_qjs defines no info, debug or trace at all.
(function () {
    const format = (...values) => values.map((value) => {
        // QuickJS's stack holds only the frames, not the message.
        if (value instanceof Error) {
            return value.stack ? String(value) + "\\n" + value.stack : String(value);
        }
        if (value !== null && typeof value === "object") {
            try {
                return JSON.stringify(value);
            } catch (_) {
                return String(value);
            }
        }
        return String(value);
    }).join(" ");
    const log = (...values) => {
        sendMessage("log", JSON.stringify([format(...values)]));
    };
    for (const level of ["log", "info", "debug", "warn", "error", "trace"]) {
        console[level] = log;
    }

    // flutter_qjs arms its timer with the delay as an int and silently drops
    // anything else, so setTimeout(r, 500 + Math.random() * 500) never fired
    // and the extension call awaiting it hung.
    const nativeSetTimeout = setTimeout;
    globalThis.setTimeout = function (callback, delay, ...args) {
        return nativeSetTimeout(
            () => callback(...args),
            Math.max(0, Math.round(Number(delay) || 0))
        );
    };
})();
String.prototype.substringAfter = function(pattern) {
    const startIndex = this.indexOf(pattern);
    if (startIndex === -1) return this.substring(0);

    const start = startIndex + pattern.length;
    return this.substring(start);
}

String.prototype.substringAfterLast = function(pattern) {
    return this.split(pattern).pop();
}

String.prototype.substringBefore = function(pattern) {
    const endIndex = this.indexOf(pattern);
    if (endIndex === -1) return this.substring(0);

    return this.substring(0, endIndex);
}

String.prototype.substringBeforeLast = function(pattern) {
    const endIndex = this.lastIndexOf(pattern);
    if (endIndex === -1) return this.substring(0);
    return this.substring(0, endIndex);
}

String.prototype.substringBetween = function(left, right) {
    let startIndex = 0;
    let index = this.indexOf(left, startIndex);
    if (index === -1) return "";
    let leftIndex = index + left.length;
    let rightIndex = this.indexOf(right, leftIndex);
    if (rightIndex === -1) return "";
    startIndex = rightIndex + right.length;
    return this.substring(leftIndex, rightIndex);
}
''');
}
