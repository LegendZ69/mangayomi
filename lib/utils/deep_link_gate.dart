/// Lets the deep links the app receives through to [deliver] once it can
/// show them.
///
/// A link that arrives while it cannot (the first run is up, with no
/// navigator to show a dialog in) is held, the latest one only, until
/// [retry] finds it ready. The same link again within [window] is dropped:
/// some platforms hand one tap over twice. Without a limit, a link once
/// received could never be followed again in that session, to retry an add
/// that failed offline or was cancelled by mistake.
class DeepLinkGate {
  DeepLinkGate({
    required this.isReady,
    required this.deliver,
    DateTime Function()? now,
    this.window = const Duration(seconds: 2),
  }) : _now = now ?? DateTime.now;

  final bool Function() isReady;
  final void Function(Uri uri) deliver;
  final DateTime Function() _now;
  final Duration window;

  Uri? _lastUri;
  DateTime? _lastAt;
  Uri? _pending;

  void receive(Uri uri) {
    final now = _now();
    final lastAt = _lastAt;
    if (uri == _lastUri && lastAt != null && now.difference(lastAt) < window) {
      return;
    }
    _lastUri = uri;
    _lastAt = now;
    _pending = uri;
    retry();
  }

  /// Delivers the held link, if any, when the app can now show it.
  void retry() {
    final uri = _pending;
    if (uri == null || !isReady()) return;
    _pending = null;
    deliver(uri);
  }
}
