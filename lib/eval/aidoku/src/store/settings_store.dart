import 'package:mangayomi/src/rust/api/aidoku_wasm.dart' as rust;

import '../util/logger.dart';

/// Key-value storage for source-specific defaults and preferences.
class SettingsStore {
  SettingsStore._();
  static final SettingsStore shared = SettingsStore._();

  final Map<String, Object?> _storage = {};

  /// The last value on its way to the engine for each key, which [flush]
  /// waits for. A key's values go one after the other: each call runs on a
  /// bridge worker of its own, so a saved value could otherwise land before
  /// the default it replaces.
  final Map<String, Future<void>> _pending = {};

  void _send(String key, int valueType, String value) {
    late final Future<void> sent;
    sent = (_pending[key] ?? Future<void>.value())
        .then(
          (_) => rust.setAidokuDefaultSetting(
            key: key,
            valueType: valueType,
            value: value,
          ),
        )
        .catchError((_) {})
        .whenComplete(() {
          if (identical(_pending[key], sent)) _pending.remove(key);
        });
    _pending[key] = sent;
  }

  /// Waits until the engine has every value set so far. Each one goes over
  /// the bridge on a worker of its own, so a source call made right after
  /// [setValue] could otherwise still read the old value.
  Future<void> flush() => Future.wait(List.of(_pending.values));

  Object? object(String key) {
    final value = _storage[key];
    AidokuLogger.debug('SettingsStore', 'object: key="$key" -> $value');
    return value;
  }

  void setValue(String key, Object? value) {
    if (value == null) {
      _storage.remove(key);
      AidokuLogger.debug('SettingsStore', 'setValue: removed key="$key"');
      try {
        _send(key, 0, '');
      } catch (_) {}
    } else {
      _storage[key] = value;
      AidokuLogger.debug('SettingsStore', 'setValue: key="$key" = $value');
      try {
        if (value is bool) {
          _send(key, 1, value.toString());
        } else if (value is int) {
          _send(key, 2, value.toString());
        } else if (value is double) {
          _send(key, 3, value.toString());
        } else if (value is String) {
          _send(key, 4, value);
        } else if (value is List) {
          _send(key, 5, value.toString());
        }
      } catch (_) {}
    }
  }

  void clear() {
    AidokuLogger.debug('SettingsStore', 'clear: clearing all settings');
    _storage.clear();
  }
}
