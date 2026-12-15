import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The server file as it is on disk: what a running server was started from
/// is compared against this to tell whether the file was replaced since.
typedef ServerJarStamp = ({String path, int size, int modifiedMs});

/// The stamp of the file at [path], or null when there is none.
Future<ServerJarStamp?> readJarStamp(String? path) async {
  if (path == null || path.isEmpty) return null;
  try {
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file) return null;
    return (
      path: path,
      size: stat.size,
      modifiedMs: stat.modified.millisecondsSinceEpoch,
    );
  } catch (_) {
    return null;
  }
}

/// What the app wrote down when it started the desktop extension server.
///
/// The native plugins on macOS and Linux only know the process they started
/// in this run of the app, so a server that outlived the app (a crash, a
/// force quit) is nobody's at the next launch. This record is how that launch
/// recognises it as its own and replaces it, instead of taking it for one the
/// user runs by hand.
class ExtensionServerLaunchRecord {
  const ExtensionServerLaunchRecord({
    required this.port,
    required this.pid,
    required this.jarPath,
    required this.jarSize,
    required this.jarModifiedMs,
    required this.startedAtMs,
    required this.appPid,
  });

  final int port;

  /// The Java process, when `ps` could name it; null on Windows.
  final int? pid;
  final String jarPath;
  final int jarSize;
  final int jarModifiedMs;
  final int startedAtMs;

  /// The app process that started the server.
  final int appPid;

  /// Whether [address] is where this server listens. Only a loopback address
  /// can be: the same port on another machine is somebody else's server.
  bool isAt(Uri? address) =>
      address != null &&
      address.port == port &&
      (address.host == '127.0.0.1' || address.host == 'localhost');

  /// Whether the configured file is no longer the one this server runs.
  bool startedFromAnotherFileThan(ServerJarStamp? now) =>
      now != null &&
      (now.path != jarPath ||
          now.size != jarSize ||
          now.modifiedMs != jarModifiedMs);

  Map<String, dynamic> toJson() => {
    'port': port,
    'pid': pid,
    'jarPath': jarPath,
    'jarSize': jarSize,
    'jarModifiedMs': jarModifiedMs,
    'startedAtMs': startedAtMs,
    'appPid': appPid,
  };

  /// Null for anything that is not a complete record, so a damaged file reads
  /// as "nothing was recorded" rather than as a server to act on.
  static ExtensionServerLaunchRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final port = json['port'];
    final pid = json['pid'];
    final jarPath = json['jarPath'];
    final jarSize = json['jarSize'];
    final jarModifiedMs = json['jarModifiedMs'];
    final startedAtMs = json['startedAtMs'];
    final appPid = json['appPid'];
    if (port is! int ||
        port <= 0 ||
        (pid != null && pid is! int) ||
        jarPath is! String ||
        jarPath.isEmpty ||
        jarSize is! int ||
        jarModifiedMs is! int ||
        startedAtMs is! int ||
        appPid is! int) {
      return null;
    }
    return ExtensionServerLaunchRecord(
      port: port,
      pid: pid as int?,
      jarPath: jarPath,
      jarSize: jarSize,
      jarModifiedMs: jarModifiedMs,
      startedAtMs: startedAtMs,
      appPid: appPid,
    );
  }
}

/// Keeps the launch record beside the window geometry: on this device only,
/// never in the synced settings, since a process id means nothing elsewhere.
class ExtensionServerStateStore {
  ExtensionServerStateStore({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  static const fileName = 'extension_server_state.json';

  final Future<Directory> Function() _directory;

  Future<File> get _file async =>
      File(p.join((await _directory()).path, fileName));

  Future<ExtensionServerLaunchRecord?> read() async {
    try {
      final file = await _file;
      if (!await file.exists()) return null;
      return ExtensionServerLaunchRecord.fromJson(
        jsonDecode(await file.readAsString()),
      );
    } catch (_) {
      // Unreadable or damaged: nothing was recorded.
      return null;
    }
  }

  Future<void> write(ExtensionServerLaunchRecord record) async {
    try {
      final file = await _file;
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(record.toJson()));
    } catch (_) {
      // Without the record the next launch reuses the server, as before.
    }
  }

  Future<void> clear() async {
    try {
      final file = await _file;
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

enum ExtensionServerStartDecision {
  /// A server answers and is to be used as it is.
  reuse,

  /// A server this app started answers, and is to be stopped and started
  /// again from the configured file.
  replace,

  /// Nothing answers: start one.
  start,
}

/// What a desktop launch does about the extension server.
///
/// [answers] is whether a server answers at [address], the saved one. Without
/// a record of that very address it is the user's own (started by hand, set
/// under Advanced) and is never touched. A recorded one is replaced when the
/// app that started it is gone, or when the configured file is no longer the
/// one it runs; never when there is nothing to start in its place
/// ([canStartConfigured]), because a stale server still beats none.
ExtensionServerStartDecision decideAtStart({
  required ExtensionServerLaunchRecord? record,
  required bool answers,
  required Uri? address,
  required bool recordedAppAlive,
  required ServerJarStamp? jarNow,
  required bool canStartConfigured,
}) {
  if (!answers) return ExtensionServerStartDecision.start;
  if (record == null || !record.isAt(address) || !canStartConfigured) {
    return ExtensionServerStartDecision.reuse;
  }
  if (!recordedAppAlive || record.startedFromAnotherFileThan(jarNow)) {
    return ExtensionServerStartDecision.replace;
  }
  return ExtensionServerStartDecision.reuse;
}

/// Who started the server that answers.
enum ExtensionServerOwner {
  /// This run of the app.
  thisSession,

  /// The app, in a run that is over or in another window.
  earlierSession,

  /// Not the app: the user runs it and entered its address.
  external,
}

/// The one line said under the server's state in Settings.
enum ExtensionServerNote { none, startedAt, leftover, external, jarChanged }

/// What Settings shows about the desktop extension server.
class ExtensionServerStatus {
  const ExtensionServerStatus({
    required this.running,
    this.port,
    this.owner = ExtensionServerOwner.external,
    this.startedAt,
    this.jarPath,
    this.jarChanged = false,
  });

  static const stopped = ExtensionServerStatus(running: false);

  /// The status of a server that does ([running]) or does not answer at
  /// [address], from what was recorded when the app last started one.
  factory ExtensionServerStatus.resolve({
    required bool running,
    required Uri? address,
    required ExtensionServerLaunchRecord? record,
    required int ownPid,
    required ServerJarStamp? jarNow,
  }) {
    if (!running) return stopped;
    if (record == null || !record.isAt(address)) {
      return ExtensionServerStatus(running: true, port: address?.port);
    }
    return ExtensionServerStatus(
      running: true,
      port: record.port,
      owner: record.appPid == ownPid
          ? ExtensionServerOwner.thisSession
          : ExtensionServerOwner.earlierSession,
      startedAt: DateTime.fromMillisecondsSinceEpoch(record.startedAtMs),
      jarPath: record.jarPath,
      jarChanged: record.startedFromAnotherFileThan(jarNow),
    );
  }

  final bool running;
  final int? port;
  final ExtensionServerOwner owner;
  final DateTime? startedAt;
  final String? jarPath;

  /// The configured file is not the one the running server was started from.
  final bool jarChanged;

  /// Only a server the app started is the app's to stop.
  bool get canStop => running && owner != ExtensionServerOwner.external;

  /// A changed file comes first: it is the one state that asks for an action.
  ExtensionServerNote get note {
    if (!running) return ExtensionServerNote.none;
    if (jarChanged) return ExtensionServerNote.jarChanged;
    return switch (owner) {
      ExtensionServerOwner.thisSession => ExtensionServerNote.startedAt,
      ExtensionServerOwner.earlierSession => ExtensionServerNote.leftover,
      ExtensionServerOwner.external => ExtensionServerNote.external,
    };
  }
}

/// The running processes by id, each with its full command line; null when
/// they cannot be listed (Windows, or no `ps`).
typedef ProcessLister = Future<Map<int, String>?> Function();

/// Sends [signal] to the process [pid]; `Process.killPid` in the app.
typedef ProcessKiller = bool Function(int pid, ProcessSignal signal);

/// `ps -A -ww -o pid=,args=` as a map. The form is the one both the BSD `ps`
/// of macOS and the procps one of Linux accept; `-ww` keeps long command
/// lines whole, which the match on the server file's path depends on.
Future<Map<int, String>?> listProcesses() async {
  if (Platform.isWindows) return null;
  try {
    final result = await Process.run('ps', ['-A', '-ww', '-o', 'pid=,args=']);
    if (result.exitCode != 0) return null;
    return parseProcessList('${result.stdout}');
  } catch (_) {
    return null;
  }
}

/// The lines of `ps -o pid=,args=`: an id, then the command line.
Map<int, String> parseProcessList(String psStdout) {
  final processes = <int, String>{};
  for (final line in const LineSplitter().convert(psStdout)) {
    final match = RegExp(r'^\s*(\d+)\s+(.+?)\s*$').firstMatch(line);
    if (match == null) continue;
    processes[int.parse(match.group(1)!)] = match.group(2)!;
  }
  return processes;
}

/// Whether [command] is the extension server as the app's plugins launch it:
/// `java -jar <jarPath> <port>`. The whole path and the port must be there,
/// so no other Java program, and no other copy of the server, is taken for it.
bool isServerCommand(
  String command, {
  required String jarPath,
  required int port,
}) => jarPath.isNotEmpty && command.endsWith('-jar $jarPath $port');

/// The process running the server started from [jarPath] on [port], or null
/// when none does; [recorded], the id written down at its start, is looked
/// at first. Nothing is ever signalled that this did not return: a recorded
/// id alone may by now belong to another program.
int? findServerPid(
  Map<int, String> processes, {
  required String jarPath,
  required int port,
  int? recorded,
}) {
  bool matches(int pid) {
    final command = processes[pid];
    return command != null &&
        isServerCommand(command, jarPath: jarPath, port: port);
  }

  if (recorded != null && matches(recorded)) return recorded;
  for (final pid in processes.keys) {
    if (matches(pid)) return pid;
  }
  return null;
}

/// Whether [command], the command line found under the id of the app that
/// started a server, is still that app ([executable]) and not a program the
/// system has since given the same id.
bool isAppCommand(String? command, String executable) =>
    command != null && command.contains(p.basename(executable));
