import 'dart:async';
import 'dart:io';

import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:path/path.dart' as path;

class AppLogger {
  static File? _logFile;
  static IOSink? _sink;
  static bool _initialized = false;
  static bool _busy = false;

  // Startup errors are raised before the settings are read, so they are held
  // here until init decides whether to write them. Bounded so a disabled
  // logger cannot grow without limit.
  static const _maxPending = 200;
  static final List<String> _pending = [];

  /// Initialize the logger. [enabled] is what the Logs switch was just set
  /// to: its settings write is still queued, so reading it back here would
  /// still find the old value. At launch it is left out and read.
  static Future<void> init({bool? enabled}) async {
    if (_initialized || _busy) return;
    _busy = true;
    try {
      enabled ??= (await settingsRepository.currentAsync)?.enableLogs ?? false;
      if (!enabled) {
        _pending.clear();
        return;
      }
      // The folder can be out of reach (no all-files access on Android, a
      // denied Documents folder on macOS): the logger then stays off, rather
      // than failing the switch and the rest of the launch with it.
      try {
        final storage = StorageProvider();
        final directory = await storage.getDefaultDirectory();
        _logFile = File(path.join(directory!.path, 'logs.txt'));

        if (await _logFile!.exists() && await _logFile!.length() > 100 * 1024) {
          await _logFile!.delete();
        }

        if (!await _logFile!.exists()) {
          await _logFile!.create(recursive: true);
        }

        _sink = _logFile!.openWrite(mode: FileMode.append);
      } catch (e) {
        _logFile = null;
        log('Logger could not open its file: $e', logLevel: LogLevel.error);
        return;
      }
      _initialized = true;

      for (final line in _pending) {
        _sink!.writeln(line);
      }
      _pending.clear();

      log('\n\nLogger initialized\n\n');
    } finally {
      _busy = false;
    }
  }

  static void log(String message, {LogLevel logLevel = LogLevel.info}) {
    final now = DateTime.now();
    final timestamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year.toString().padLeft(4, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';

    final logMessage = '[$timestamp][${logLevel.toString()}] $message';
    if (!_initialized || _sink == null) {
      if (_pending.length >= _maxPending) _pending.removeAt(0);
      _pending.add(logMessage);
      return;
    }
    _sink!.writeln(logMessage);
  }

  static Future<void> dispose() async {
    if (!_initialized || _busy) return;
    _busy = true;
    try {
      await _sink?.flush();
      await _sink?.close();
      _sink = null;
      _logFile = null;
      _initialized = false;
    } finally {
      _busy = false;
    }
  }
}

enum LogLevel {
  debug,
  info,
  warning,
  error;

  @override
  String toString() {
    switch (this) {
      case LogLevel.debug:
        return 'DEBUG';
      case LogLevel.info:
        return 'INFO';
      case LogLevel.warning:
        return 'WARNING';
      case LogLevel.error:
        return 'ERROR';
    }
  }
}
