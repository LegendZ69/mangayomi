import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// One error the app caught and kept so it can be reported later.
///
/// This is deliberately small. It holds what a maintainer needs to act on an
/// error — what it was, where it happened, which build — and nothing about
/// what the reader was reading.
@immutable
class CrashReport {
  const CrashReport({
    required this.time,
    required this.source,
    required this.error,
    this.stack,
    this.screen,
    this.occurrences = 1,
  });

  /// When it was caught, local time.
  final DateTime time;

  /// Which of the app's error handlers caught it, e.g. `FlutterError`.
  final String source;

  /// The exception, already redacted.
  final String error;

  /// The stack, already redacted and trimmed. Null when there wasn't one.
  final String? stack;

  /// The route the app was on, e.g. `/mangaDetail`. Null before the first
  /// navigation.
  final String? screen;

  /// How many identical errors were folded into this entry.
  final int occurrences;

  /// A plain sentence naming the likely cause, or null when the error does not
  /// match anything recognisable.
  String? get likelyCause => describeLikelyCause(error);

  /// The first line of [error], which is the part worth putting in a title.
  String get summary {
    final line = error.split('\n').first.trim();
    return line.length <= 120 ? line : '${line.substring(0, 117)}...';
  }

  Map<String, dynamic> toJson() => {
    'time': time.toIso8601String(),
    'source': source,
    'error': error,
    if (stack != null) 'stack': stack,
    if (screen != null) 'screen': screen,
    if (occurrences > 1) 'occurrences': occurrences,
  };

  static CrashReport? fromJson(Map<String, dynamic> json) {
    final time = DateTime.tryParse(json['time'] as String? ?? '');
    final error = json['error'] as String?;
    if (time == null || error == null) return null;
    return CrashReport(
      time: time,
      source: json['source'] as String? ?? 'unknown',
      error: error,
      stack: json['stack'] as String?,
      screen: json['screen'] as String?,
      occurrences:
          (json['occurrences'] is int && (json['occurrences'] as int) > 0)
          ? json['occurrences'] as int
          : 1,
    );
  }
}

/// Turns an error into a sentence a reader can act on, or null when it is not
/// one of the shapes this app produces often enough to name.
///
/// This is a guess presented as a guess. It exists so a report says something
/// more useful than the exception's class name, not to replace the stack.
String? describeLikelyCause(String error) {
  final e = error.toLowerCase();
  // Pages and covers of Mihon extensions come through the extension server's
  // proxy, and the image loader names it in the cause. Asked first: the
  // network branches below would otherwise claim "connection refused" for a
  // server that simply is not running.
  if (e.contains('no answer from the extension server')) {
    return 'The extension server was not running when the image was asked '
        'for. Starting it again, then reloading the chapter, usually brings '
        'the pages back.';
  }
  if (e.contains('http 404 from the extension server')) {
    return 'The extension server no longer knew this image: it was restarted '
        'after the chapter was opened, so the page list is older than the '
        'running server. Reloading the chapter fetches new links.';
  }
  if (e.contains('from the extension server')) {
    return "The extension's own request to the source failed. The message "
        "after the status is the source's answer, passed on by the "
        'extension server.';
  }
  if (e.contains('cloudflare') || e.contains('ddos-guard')) {
    return 'The source is behind Cloudflare and the check did not pass. '
        'Opening the source in the built-in browser once usually clears it.';
  }
  if (e.contains('socketexception') ||
      e.contains('failed host lookup') ||
      e.contains('connection closed') ||
      e.contains('connection refused')) {
    return 'The app could not reach the network or the source was unreachable.';
  }
  if (e.contains('timeoutexception') || e.contains('timed out')) {
    return 'A request took too long to answer.';
  }
  if (e.contains('handshakeexception') || e.contains('certificate')) {
    return 'The secure connection to the source could not be established.';
  }
  if (e.contains('isarerror') && e.contains('transaction')) {
    return 'A database write ran inside another one. This is an app bug, not '
        'something the reader did.';
  }
  if (e.contains('isarerror')) {
    return 'The database rejected an operation.';
  }
  if (e.contains('filesystemexception') || e.contains('permission denied')) {
    return 'A file could not be read or written, often a storage permission.';
  }
  if (e.contains('failed to load') &&
      RegExp(
        r'https?://(?:127\.0\.0\.1|localhost|\[::1\])(?::\d+)?/',
      ).hasMatch(e)) {
    return 'An image served by the local extension server could not be '
        'loaded. The server may have restarted or not been running yet; '
        'reloading the chapter or entry usually restores it.';
  }
  if (e.contains('failed to load') && e.contains('http')) {
    return 'An image could not be loaded. The source may need headers the '
        'extension is not sending, or the link may have expired.';
  }
  if (e.contains('unimplementederror')) {
    return 'Something the app asked for is not implemented on this platform.';
  }
  if (e.contains('rangeerror') || e.contains('null check operator')) {
    return 'The app assumed something was there and it was not. This is an app '
        'bug.';
  }
  return null;
}

/// Whether [error] is a thing that goes wrong rather than a thing that is
/// broken.
///
/// A cover that 404s, a CDN that times out, a source that is down: these are
/// expected on a network, they already show as a broken image in the UI, and
/// nothing in the app needs changing when one happens. They still reach
/// FlutterError.onError, though, because an ImageProvider reports a failed
/// load whether or not the widget drew a placeholder for it.
///
/// Left unfiltered they raise the "something went wrong" banner and get filed
/// as bugs. Issues #915 and #916 are exactly that: two reports about images
/// not loading from a CDN, sent through the reporter as if the app had
/// crashed.
///
/// These are still recorded, because "images stopped loading" is worth being
/// able to look up. They just do not interrupt anybody.
bool isExpectedFailure(Object error) {
  final text = error.toString().toLowerCase();
  return text.contains('failed to load http') ||
      text.contains('failed to load data:image') ||
      text.contains('networkimageloadexception') ||
      text.contains('socketexception') ||
      text.contains('failed host lookup') ||
      text.contains('no such host is known') ||
      text.contains('name or service not known') ||
      text.contains('temporary failure in name resolution') ||
      text.contains('network is unreachable') ||
      text.contains('connection closed') ||
      text.contains('connection reset') ||
      text.contains('connection refused') ||
      text.contains('connection aborted') ||
      text.contains('broken pipe') ||
      text.contains('timeoutexception') ||
      text.contains('timed out') ||
      text.contains('handshakeexception') ||
      text.contains('cloudflare') ||
      text.contains('ddos-guard') ||
      // What a half-downloaded or non-image response decodes to. #927 shows
      // the sequence plainly in its own recent-errors block: two failed
      // MangaDex page loads, then this, seconds apart. It is the same failure
      // one step further along, not a separate bug.
      text.contains('could not decompress image') ||
      text.contains('invalid image data') ||
      text.contains('could not instantiate image codec') ||
      text.contains('imagecodecexception') ||
      // The Rust HTTP stack's transport errors, which are the same network
      // failures one layer down. #933 is one of these.
      text.contains('rhttpunknownexception') ||
      text.contains('hyper_util') ||
      RegExp(r'(?:http\s*)?status(?:\s*code)?\s*[:=]?\s*[45]\d\d')
          .hasMatch(text);
}

/// Whether [error] came from an extension rather than from the app.
///
/// Extensions are third-party code the app runs in an interpreter, and when
/// one is wrong the fix belongs in the repository it came from. #914 is an
/// extension calling `.toList()` on a Map, filed here because the reporter had
/// no way to tell the difference and the app offered them a button.
///
/// d4rt prefixes everything it raises with "Runtime Error:", and wraps
/// failures inside bridged calls with a recognisable phrase, so this can be
/// told apart from an app bug with reasonable confidence.
bool isExtensionFailure(Object error, {String? source, String? stack}) {
  final text = error.toString();
  final stackText = stack ?? '';
  return source == 'updateMangaDetail' ||
      stackText.contains('package:mangayomi/eval/') ||
      stackText.contains('package:d4rt/') ||
      stackText.contains('package:flutter_qjs/') ||
      // d4rt, the Dart interpreter
      text.startsWith('Runtime Error:') ||
      text.startsWith('SourceCodeException:') ||
      text.startsWith('JavaScriptError:') ||
      text.startsWith('JSException:') ||
      text.contains('Native error during bridged method call') ||
      text.contains('Undefined property or method') ||
      // Mihon extensions, which are Kotlin and fail their own way. #935 is a
      // source answering 500 and the extension's deserialisation reporting a
      // missing field, named by its JVM package.
      text.contains('eu.kanade.tachiyomi.extension') ||
      text.contains("is required for type with serial name") ||
      // LNReader plugins. #936 is a plugin returning a novel with no path.
      // The old wording is still matched because reports keep arriving from
      // builds that predate the clearer message.
      text.contains('path is null') ||
      text.contains('returned a novel with no path');
}

enum CrashReportScope { app, extension, external }

/// Decides who can act on a report using all the context the recorder kept.
///
/// Text alone is not enough: #961 is a generic [FormatException], but its
/// `updateMangaDetail` source tag says it came from extension output. Stack
/// markers cover interpreter failures that reach a global error handler and
/// therefore have a generic source tag.
CrashReportScope crashReportScope(CrashReport report) {
  if (isExtensionFailure(
    report.error,
    source: report.source,
    stack: report.stack,
  )) {
    return CrashReportScope.extension;
  }
  if (isExpectedFailure(report.error)) return CrashReportScope.external;
  return CrashReportScope.app;
}

/// Whether this report belongs in Mangayomi's issue tracker.
///
/// Network/image failures need retry or source-specific help, while extension
/// failures belong to the extension. Offering either a Mangayomi bug button
/// creates reports that cannot lead to an app fix.
bool isReportableFailure(CrashReport report) =>
    crashReportScope(report) == CrashReportScope.app;

/// A stable key for "this same thing went wrong again".
///
/// The first line only, with digits flattened, so two runs of the same fault
/// match even though their addresses, ids and timestamps differ. #917 and #918
/// are one crash reported twice by one person, which is what this is for.
String fingerprintOf(Object error) {
  final first = error.toString().split('\n').first.trim();
  return first.replaceAll(RegExp(r'\d+'), '#').toLowerCase();
}

/// Strips anything from [text] that identifies the reader or what they were
/// reading, so a report can be sent without sending their library with it.
///
/// URLs keep their host and lose their path, which is what makes a source
/// recognisable without naming a title. Home directories become `~`, which
/// also removes the account name from every file path in a stack. The rest
/// of a file path keeps only the folders the app or the system names and the
/// file's extension: below them a download's path is the source, the title
/// and the chapter, which is what the reader was reading.
String redact(String text) {
  var out = text.replaceAllMapped(
    // Without the user and password some links carry before the host.
    RegExp(r'https?://(?:[^\s/@"\)]*@)?([^\s/"\)]+)(/[^\s"\)]*)?'),
    (m) => 'https://${m.group(1)}/...',
  );
  out = out.replaceAll(RegExp(r'/(?:Users|home)/[^/\s]+'), '~');
  out = out.replaceAll(
    RegExp(r'C:\\Users\\[^\\\s]+', caseSensitive: false),
    '~',
  );
  out = _redactPaths(out);
  // Anything that looks like a credential, in a header dump or a query.
  out = out.replaceAllMapped(
    RegExp(
      r'(authorization|cookie|token|api[_-]?key|password|secret)'
      r'''(["']?\s*[:=]\s*["']?)([^\s,;"'}\)]+)''',
      caseSensitive: false,
    ),
    (m) => '${m.group(1)}${m.group(2)}<removed>',
  );
  return out;
}

/// Where a file path begins: in quotes, as dart:io's exceptions give one, or
/// at the start of a word.
final _pathStart = RegExp(
  r'''(['"])(?=/|~[/\\]|[A-Za-z]:\\)'''
  r'|(?:(?<=^|[\s(=\[])|(?<=file://))(?=/[^\s/]|~[/\\])'
  r'|(?<![A-Za-z0-9])(?=[A-Za-z]:\\)',
  multiLine: true,
);

/// The rest of a file's name after a space, up to an extension a download
/// or the app's own files have.
final _spacedFileName = RegExp(
  r'''(?: [^\s'"/\\]+){1,4}?\.(?:cbz|zip|epub|pdf|jpe?g|png|webp|gif|avif|'''
  r'''mp4|mkv|webm|ts|srt|vtt|ass|html|txt|json|part)(?=[\s'"),:;]|$)''',
  caseSensitive: false,
);

/// Names the app and the systems it runs on give their folders and files.
/// They say where a file was without saying what it was; any other name in a
/// path was given by the reader or by a source.
const _plainPathNames = {
  '~',
  'mangayomi',
  'downloads',
  'manga',
  'anime',
  'novel',
  'databases',
  'extension_server',
  'torrents',
  'tmp',
  'mpv',
  'backup',
  'documents',
  'library',
  'application support',
  'caches',
  'appdata',
  'roaming',
  'local',
  'storage',
  'emulated',
  'sdcard',
  '0',
  'var',
  'mobile',
  'containers',
  'data',
  'application',
  'private',
  'user',
  'volumes',
  'mnt',
  'logs.txt',
  'crash_reports.json',
  'native_crash.txt',
};

String _redactPaths(String text) {
  final out = StringBuffer();
  var cursor = 0;
  while (true) {
    final match = _pathStart.allMatches(text, cursor).firstOrNull;
    if (match == null) break;
    final quote = match.group(1);
    final start = match.end;
    final end = quote == null
        ? _unquotedPathEnd(text, start)
        : _quotedPathEnd(text, start, quote);
    out
      ..write(text.substring(cursor, start))
      ..write(_redactPath(text.substring(start, end)));
    cursor = end;
  }
  out.write(text.substring(cursor));
  return out.toString();
}

/// The last quote on the line rather than the first: titles have apostrophes.
int _quotedPathEnd(String text, int start, String quote) {
  var lineEnd = text.indexOf('\n', start);
  if (lineEnd < 0) lineEnd = text.length;
  final close = text.lastIndexOf(quote, lineEnd - 1);
  return close > start ? close : _unquotedPathEnd(text, start);
}

int _unquotedPathEnd(String text, int start) {
  // An apostrophe inside a word is a title's (JoJo's), not a closing quote.
  final word = RegExp(r'''(?:[^\s'"]|'(?=[^\s'"]))*''');
  var end = word.matchAsPrefix(text, start)!.end;
  // A folder with spaces in its name ("Chapter 12 The Reunion"): the path
  // goes on through the next few words while one of them is still a part of
  // it, rather than a path or a link of its own.
  var next = end;
  var words = 0;
  while (words < 6 && next < text.length && text[next] == ' ') {
    final from = next + 1;
    next = word.matchAsPrefix(text, from)!.end;
    final part = text.substring(from, next);
    if (part.contains('://') ||
        RegExp(r'^(?:[/~]|[A-Za-z]:\\)').hasMatch(part)) {
      break;
    }
    words++;
    if (part.contains('/') || part.contains(r'\')) {
      end = next;
      words = 0;
    }
  }
  return _spacedFileName.matchAsPrefix(text, end)?.end ?? end;
}

/// Keeps the names in [_plainPathNames] and the file's extension, and folds
/// every other name into `...`.
String _redactPath(String path) {
  // A line and column, or the bracket closing a stack frame, stays as it is.
  final suffix = RegExp(r'(?::\d+)*[)\].,;:]*$').firstMatch(path)!.group(0)!;
  final body = path.substring(0, path.length - suffix.length);
  final parts = body.split(RegExp(r'[/\\]'));
  // A single name under the root is a route more often than a file.
  if (parts.length <= 2 && parts.first.isEmpty) return path;
  final kept = <String>[];
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    final extension = i == parts.length - 1
        ? RegExp(r'\.[A-Za-z0-9]{1,5}$').firstMatch(part)?.group(0)
        : null;
    if (part.isEmpty ||
        _plainPathNames.contains(part.toLowerCase()) ||
        (i == 0 && RegExp(r'^[A-Za-z]:$').hasMatch(part))) {
      kept.add(part);
    } else if (extension != null) {
      kept.add('*$extension');
    } else if (kept.isEmpty || kept.last != '...') {
      kept.add('...');
    }
  }
  return kept.join(body.contains('/') ? '/' : r'\') + suffix;
}

/// The errors the app caught, kept across launches so they can be reported.
///
/// Recording is on for everyone. It is not the verbose log behind the "Enable
/// logs" setting — that stays off by default and stays opt-in. This keeps only
/// caught errors, at most [_max] of them, in a file of a few kilobytes, and
/// none of it leaves the device unless the reader sends it.
class CrashReports {
  CrashReports._();

  static const _max = 10;
  static const _fileName = 'crash_reports.json';

  static final List<CrashReport> _reports = [];

  /// Fingerprints the reader has already opened a report for. Kept so the
  /// same fault is not filed twice, which is what #917 and #918 are.
  static final Set<String> _reported = {};

  /// Recorded before [init] found somewhere to put them. The handlers are
  /// installed before storage is resolved, so a startup error arrives with
  /// nowhere to go and waits here.
  static final List<CrashReport> _pending = [];
  static File? _file;
  static String? _screen;
  static bool _seen = false;
  static bool _loaded = false;
  static Timer? _pendingFlush;

  /// How long an expected failure may wait to be written, so a storm of
  /// them (every page of a chapter failing to load) is one write rather
  /// than one synchronous, flushed write on the UI thread each.
  @visibleForTesting
  static const flushDelay = Duration(seconds: 1);

  /// The route the app is on, fed by [CrashRouteObserver].
  static set screen(String? value) => _screen = value;

  /// Everything kept, newest last.
  static List<CrashReport> get reports => List.unmodifiable(_reports);

  /// The most recent error, or null when nothing has gone wrong.
  static CrashReport? get latest => _reports.isEmpty ? null : _reports.last;

  /// Whether there is something the reader has not been shown yet.
  static bool get hasUnseen => _reports.isNotEmpty && !_seen;

  /// Loads what earlier runs recorded. Anything recorded before this runs is
  /// kept in memory and written out here, so an error during startup is not
  /// lost just because storage was not ready yet.
  ///
  /// [legacyDirectory] is where earlier builds kept the file. It is read when
  /// [directory] has none yet, so an upgrade keeps the history and what was
  /// already reported, and it is left where it is.
  static Future<void> init(Directory? directory, {Directory? legacyDirectory}) {
    final future = _init(directory, legacyDirectory);
    _ready = future;
    return future;
  }

  /// Completes once what earlier runs recorded has been loaded, so anything
  /// asking whether there is something to report waits for the answer rather
  /// than racing it.
  static Future<void> get ready => _ready ?? Future.value();
  static Future<void>? _ready;

  static Future<void> _init(
    Directory? directory,
    Directory? legacyDirectory,
  ) async {
    if (directory == null) return;
    final file = File(p.join(directory.path, _fileName));
    String? stored;
    try {
      // Nothing else creates it, and a write into a folder that is not there
      // is lost without a word.
      await directory.create(recursive: true);
      if (await file.exists()) {
        stored = await file.readAsString();
      } else if (legacyDirectory != null) {
        final legacy = File(p.join(legacyDirectory.path, _fileName));
        if (await legacy.exists()) stored = await legacy.readAsString();
      }
    } catch (_) {}
    // Only now, after the reads: an error recorded while they ran waits in
    // [_pending]. With the file already set it was written over the history
    // before that was read, then counted again from the file and from
    // [_pending].
    _file = file;
    _reports.clear();
    try {
      if (stored != null) {
        final decoded = jsonDecode(stored);
        // Earlier builds wrote a bare list. Read it rather than throwing the
        // reader's history away on upgrade.
        final entries = decoded is List
            ? decoded
            : (decoded is Map ? decoded['reports'] as List? : null) ?? const [];
        for (final entry in entries) {
          if (entry is! Map) continue;
          final report = CrashReport.fromJson(Map<String, dynamic>.from(entry));
          if (report != null) _recordOccurrence(_reports, report);
        }
        if (decoded is Map) {
          for (final f in (decoded['reported'] as List?) ?? const []) {
            if (f is String) _reported.add(f);
          }
        }
      }
    } catch (_) {
      // A corrupt file is not worth a crash inside the crash reporter.
      _reports.clear();
    }
    // A startup failure that waited is as new as one recorded after this.
    _seen = _reports.isEmpty && !_pending.any(isReportableFailure);
    final hadPending = _pending.isNotEmpty;
    for (final report in _pending) {
      _recordOccurrence(_reports, report);
    }
    _pending.clear();
    _loaded = true;
    _trim();
    if (hadPending) _flush();
  }

  /// Records one caught error.
  ///
  /// Called from error handlers, so it must not throw and must not await:
  /// anything that fails here would be an error raised while handling an
  /// error.
  static void record({
    required String source,
    required Object error,
    StackTrace? stack,
    String? screen,
  }) {
    try {
      final raw = error.toString();
      // A cooldown memo refuses to retry a URL whose actual failure was
      // already recorded moments ago; recording it again only creates noise.
      if (raw.contains('recently; not retried yet.')) return;
      final report = CrashReport(
        time: DateTime.now(),
        source: source,
        error: redact(raw),
        stack: stack == null ? null : _trimStack(redact(stack.toString())),
        // A native crash is reported on the launch after it happened, so it
        // has to say where it was rather than where we are now.
        screen: screen ?? _screen,
      );
      _recordOccurrence(_reports, report);
      if (!_loaded) _recordOccurrence(_pending, report);
      // Kept for diagnostics, but only an app failure can raise a future
      // notice or be offered to the app's issue tracker.
      final reportable = isReportableFailure(report);
      if (reportable) _seen = false;
      _trim();
      // An app failure may be the last thing this process does: written now.
      // Before [init] there is no file and [init] writes what waited; no
      // timer then, which a widget test would also find still pending.
      if (reportable) {
        _flush();
      } else if (_file != null) {
        _pendingFlush ??= Timer(flushDelay, _flush);
      }
    } catch (_) {}
  }

  /// Whether this fault has already been sent somewhere.
  static bool wasReported(CrashReport report) =>
      _reported.contains(fingerprintOf(report.error));

  /// Records that the reader opened a report for this fault.
  static void markReported(CrashReport report) {
    _reported.add(fingerprintOf(report.error));
    _flush();
  }

  /// Marks what is kept as shown, so the banner stops offering it.
  static void markSeen() {
    _seen = true;
  }

  /// Throws everything away, at the reader's request.
  static void clear() {
    _reports.clear();
    _pending.clear();
    _seen = true;
    _flush();
  }

  /// Puts the reporter back to how a fresh process finds it. All of this is
  /// process-global, so a test that wants a second launch has to say so.
  @visibleForTesting
  static void resetForTest() {
    _reports.clear();
    _pending.clear();
    _reported.clear();
    _file = null;
    _screen = null;
    _seen = false;
    _loaded = false;
    _ready = null;
    _pendingFlush?.cancel();
    _pendingFlush = null;
  }

  static void _trim() {
    if (_reports.length > _max) {
      _reports.removeRange(0, _reports.length - _max);
    }
    // Capped too: when storage never resolves, [init] never empties it.
    if (_pending.length > _max) {
      _pending.removeRange(0, _pending.length - _max);
    }
  }

  static final _loopbackPortPattern = RegExp(
    r'(https?://(?:127\.0\.0\.1|localhost|\[::1\])):\d+|'
    r'(127\.0\.0\.1|localhost|\[::1\]):\d+',
    caseSensitive: false,
  );

  /// Normalizes ephemeral extension-server loopback ports so repeated failures
  /// across app restarts fold into a single entry rather than filling history.
  static String _dedupeErrorKey(String error) => error.replaceAllMapped(
    _loopbackPortPattern,
    (m) => '${m.group(1) ?? m.group(2)}:<port>',
  );

  /// Keeps the newest context for a repeated error without letting one noisy
  /// image or callback occupy the whole ten-entry history.
  static void _recordOccurrence(List<CrashReport> reports, CrashReport report) {
    final reportKey = _dedupeErrorKey(report.error);
    final existingIndex = reports.indexWhere(
      (existing) =>
          existing.source == report.source &&
          existing.screen == report.screen &&
          _dedupeErrorKey(existing.error) == reportKey,
    );
    if (existingIndex == -1) {
      reports.add(report);
      return;
    }

    final existing = reports.removeAt(existingIndex);
    reports.add(
      CrashReport(
        time: report.time,
        source: report.source,
        error: report.error,
        stack: report.stack ?? existing.stack,
        screen: report.screen,
        occurrences: existing.occurrences + report.occurrences,
      ),
    );
  }

  static void _flush() {
    // Whatever was waiting is part of this write.
    _pendingFlush?.cancel();
    _pendingFlush = null;
    final file = _file;
    if (file == null) return;
    try {
      file.writeAsStringSync(
        jsonEncode({
          'reports': _reports.map((e) => e.toJson()).toList(),
          'reported': _reported.toList(),
        }),
        flush: true,
      );
    } catch (_) {}
  }

  /// Keeps the frames that point at this app plus a little context. A full
  /// stack is mostly framework frames and does not fit in a prefilled issue.
  static String _trimStack(String stack) {
    const maxLines = 24;
    final lines = stack.split('\n');
    if (lines.length <= maxLines) return stack.trim();
    return [
      ...lines.take(maxLines),
      '... ${lines.length - maxLines} more frames',
    ].join('\n').trim();
  }
}
