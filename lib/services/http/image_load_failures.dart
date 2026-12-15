import 'dart:async';
import 'dart:io';

import 'package:mangayomi/l10n/generated/app_localizations.dart';

/// Whether [uri] is a page or cover served by the bundled extension server's
/// loopback proxy (`http://127.0.0.1:<port>/image/<token>`). Its tokens live
/// only as long as the server that issued them.
bool isLoopbackProxyUrl(Uri uri) =>
    (uri.host == '127.0.0.1' || uri.host == 'localhost' || uri.host == '::1') &&
    uri.path.startsWith('/image/');

/// What went wrong when an image would not load.
enum ImageFailureKind {
  /// The extension server did not answer at all: it is not running.
  serverUnreachable,

  /// The extension server no longer knows the image's token (404): it was
  /// restarted after the page list was fetched.
  proxyUnknownImage,

  /// The extension server answered with an error of its own, usually the
  /// extension's request to the source failing; [ImageLoadFailure.detail]
  /// holds its message.
  proxyUpstream,

  /// Any other host answered with something other than 200.
  httpStatus,

  /// The connection failed: a timeout, a refused or reset connection, a
  /// failed lookup or handshake.
  network,

  /// Something else, kept for the error log but not explained on screen.
  other,
}

/// Why an image would not load, kept so the reader and the error log can say
/// so instead of only "failed".
class ImageLoadFailure {
  const ImageLoadFailure(
    this.kind, {
    this.status,
    this.detail,
    this.fromExtensionServer = false,
  });

  final ImageFailureKind kind;

  /// The HTTP status, when there was an answer.
  final int? status;

  /// The extension server's own message, or the error's text; one line, at
  /// most [maxDetailLength] characters.
  final String? detail;

  /// Whether the image was asked of the extension server's proxy.
  final bool fromExtensionServer;

  static const maxDetailLength = 300;

  /// The cause in a few words, for the error log. It names the extension
  /// server whenever the image came through it, which is what the error
  /// report's likely cause keys on, and never holds the image's URL. For any
  /// other host it is what the error used to say ("HTTP 403", the
  /// exception's text).
  String describe() {
    final status = this.status;
    if (fromExtensionServer) {
      if (status != null) {
        return 'HTTP $status from the extension server'
            '${detail != null ? ': $detail' : ''}';
      }
      if (kind == ImageFailureKind.serverUnreachable) {
        return 'no answer from the extension server'
            '${detail != null ? ' ($detail)' : ''}';
      }
      return 'request to the extension server failed'
          '${detail != null ? ' ($detail)' : ''}';
    }
    if (status != null) return 'HTTP $status';
    return detail ?? 'No response';
  }

  @override
  String toString() => describe();
}

/// Turns an answer or an error for [uri] into an [ImageLoadFailure].
///
/// [body] is the start of the answer's body; it is kept only for the
/// extension server, whose plain-text message names the cause, never for
/// another host, whose error page would only add HTML to the log.
ImageLoadFailure classifyImageFailure(
  Uri uri, {
  int? status,
  String? body,
  Object? error,
}) {
  final proxy = isLoopbackProxyUrl(uri);
  if (status != null) {
    if (!proxy) {
      return ImageLoadFailure(ImageFailureKind.httpStatus, status: status);
    }
    return ImageLoadFailure(
      status == HttpStatus.notFound
          ? ImageFailureKind.proxyUnknownImage
          : ImageFailureKind.proxyUpstream,
      status: status,
      detail: _oneLine(body),
      fromExtensionServer: true,
    );
  }
  final text = error?.toString();
  final lower = text?.toLowerCase() ?? '';
  final timedOut =
      error is TimeoutException ||
      lower.contains('timeoutexception') ||
      lower.contains('timed out');
  final connection =
      error is SocketException ||
      error is HandshakeException ||
      lower.contains('socketexception') ||
      lower.contains('connection refused') ||
      lower.contains('actively refused') ||
      lower.contains('connection reset') ||
      lower.contains('connection closed') ||
      lower.contains('connection failed') ||
      lower.contains('failed host lookup') ||
      lower.contains('handshakeexception') ||
      lower.contains('rhttpconnectionexception') ||
      lower.contains('network is unreachable');
  // A server that answers nothing on its own machine is one that is not
  // running; a slow answer is the extension still waiting on its source.
  if (proxy && connection && !timedOut) {
    return ImageLoadFailure(
      ImageFailureKind.serverUnreachable,
      detail: _oneLine(text),
      fromExtensionServer: true,
    );
  }
  return ImageLoadFailure(
    timedOut || connection ? ImageFailureKind.network : ImageFailureKind.other,
    detail: proxy ? _oneLine(text) : text,
    fromExtensionServer: proxy,
  );
}

String? _oneLine(String? text) {
  if (text == null) return null;
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (line.isEmpty) return null;
  return line.length <= ImageLoadFailure.maxDetailLength
      ? line
      : line.substring(0, ImageLoadFailure.maxDetailLength);
}

/// The last images that failed to load, and why, by URL: the image provider
/// records them and the reader's failed page reads them back, since the
/// error an image provider fails with does not reach the widget that shows
/// the failure.
class ImageLoadFailures {
  ImageLoadFailures._();

  static const capacity = 200;

  // Insertion-ordered, so the first key is the oldest.
  static final _failures = <String, ImageLoadFailure>{};

  static void record(String url, ImageLoadFailure failure) {
    // Moved to the end, so the oldest is the one dropped.
    _failures.remove(url);
    _failures[url] = failure;
    while (_failures.length > capacity) {
      _failures.remove(_failures.keys.first);
    }
  }

  static ImageLoadFailure? of(String? url) =>
      url == null ? null : _failures[url];

  static void clear(String url) => _failures.remove(url);

  static void clearAll() => _failures.clear();
}

/// The sentence a failed page shows under its title, or null when the cause
/// is not one a reader can act on.
String? imageFailureMessage(AppLocalizations l10n, ImageLoadFailure? failure) {
  if (failure == null) return null;
  return switch (failure.kind) {
    ImageFailureKind.serverUnreachable => l10n.image_error_server_not_running,
    ImageFailureKind.proxyUnknownImage => l10n.image_error_server_restarted,
    ImageFailureKind.proxyUpstream =>
      failure.detail != null
          ? l10n.image_error_source_answer(failure.detail!)
          : l10n.image_error_http_status(failure.status ?? 0),
    ImageFailureKind.httpStatus => l10n.image_error_http_status(
      failure.status ?? 0,
    ),
    ImageFailureKind.network => l10n.image_error_network,
    ImageFailureKind.other => null,
  };
}
