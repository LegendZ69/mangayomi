import 'dart:async';

bool useLogger = false;

class Logger {
  static final StreamController<(LoggerLevel, String, DateTime)>
  _logStreamController =
      StreamController<(LoggerLevel, String, DateTime)>.broadcast();

  static StreamController<(LoggerLevel, String, DateTime)>
  get logStreamController => _logStreamController;

  // Only streamed: a listener (the extension editor's console) keeps what it
  // shows. A list of every line, which nothing read, grew for the life of
  // the process.
  static void add(LoggerLevel level, String content) {
    _logStreamController.add((level, content, DateTime.now()));
  }
}

enum LoggerLevel { error, warning, info }
