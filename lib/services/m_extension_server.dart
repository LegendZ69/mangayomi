import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:m_extension_server/m_extension_server.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/extension_server_state.dart';
import 'package:mangayomi/utils/platform_utils.dart';

/// Whether the desktop extension server answers, as far as the app knows.
enum ExtensionServerPhase { unknown, starting, running, stopped }

/// Whether [baseUrl] answers as the extension server, by its "/capabilities"
/// marker. The saved address outlives the process, so a bare 200 may come
/// from whatever service was handed the port since; and a peer that accepts
/// the connection without answering must not hang whoever asked, hence the
/// [timeout].
Future<bool> isExtensionServerAt(
  String baseUrl, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  try {
    final res = await http
        .get(Uri.parse("$baseUrl/capabilities"))
        .timeout(timeout);
    return res.statusCode == 200 && res.body.contains('"mangayomiMihonBridge"');
  } catch (_) {
    return false;
  }
}

/// Whether the app runs the server at [baseUrl] itself: a loopback address on
/// a desktop, where it starts the configured file there.
bool isAppManagedServerAddress(String baseUrl, {required bool desktop}) {
  if (!desktop) return false;
  final host = Uri.tryParse(baseUrl)?.host;
  if (host == null) return false;
  return host == 'localhost' ||
      (InternetAddress.tryParse(host)?.isLoopback ?? false);
}

/// Whether a server answers at [baseUrl], the saved address.
///
/// Only a server the app manages itself ([isAppManagedServerAddress]) is
/// known by its marker. One the user runs elsewhere and entered by hand (an
/// older server, another machine, a phone's bridge) may have none, and taken
/// for not running it had its address replaced by a local server's at every
/// launch: for it a 200 on "/" is enough, as before the marker.
Future<bool> isServerRunningAt(
  String baseUrl, {
  required bool desktop,
  Duration timeout = const Duration(seconds: 2),
}) async {
  if (isAppManagedServerAddress(baseUrl, desktop: desktop)) {
    return isExtensionServerAt(baseUrl, timeout: timeout);
  }
  try {
    final res = await http.get(Uri.parse("$baseUrl/")).timeout(timeout);
    return res.statusCode == 200;
  } catch (_) {
    return false;
  }
}

/// Ends a server the app recorded starting but holds no handle on any more,
/// and says whether nothing answers on its port afterwards.
///
/// The process is only signalled when `ps` shows it running the recorded file
/// on the recorded port, so an id the system has given to another program is
/// never touched; and when `ps` shows no such process, whatever answers on
/// the port is not the recorded server and is left alone. Only where
/// processes cannot be listed at all (Windows, no `ps`) is the server asked
/// to stop itself; one that has no "/stop" just keeps running.
Future<bool> stopLeftoverServer(
  ExtensionServerLaunchRecord record, {
  ProcessLister lister = listProcesses,
  ProcessKiller killer = Process.killPid,
  Duration pollEvery = const Duration(milliseconds: 200),
  Duration termGrace = const Duration(seconds: 3),
}) async {
  final baseUrl = "http://127.0.0.1:${record.port}";
  const brief = Duration(seconds: 1);
  int? serverPid(Map<int, String> processes) => findServerPid(
    processes,
    jarPath: record.jarPath,
    port: record.port,
    recorded: record.pid,
  );

  var processes = await lister();
  if (processes == null) {
    if (!await isExtensionServerAt(baseUrl, timeout: brief)) return true;
    try {
      await http.get(Uri.parse("$baseUrl/stop")).timeout(brief);
    } catch (_) {}
    for (
      var waited = Duration.zero;
      waited < const Duration(seconds: 2);
      waited += pollEvery
    ) {
      await Future.delayed(pollEvery);
      if (!await isExtensionServerAt(baseUrl, timeout: brief)) return true;
    }
    return false;
  }

  var serverProcess = serverPid(processes);
  if (serverProcess != null) {
    // SIGTERM lets the JVM run its shutdown hooks; SIGKILL is for one that
    // has not gone by the end of [termGrace].
    killer(serverProcess, ProcessSignal.sigterm);
    for (var waited = Duration.zero; waited < termGrace; waited += pollEvery) {
      await Future.delayed(pollEvery);
      processes = await lister();
      serverProcess = processes == null ? null : serverPid(processes);
      if (serverProcess == null) break;
    }
    if (serverProcess != null) {
      killer(serverProcess, ProcessSignal.sigkill);
      await Future.delayed(pollEvery);
    }
  }
  return !await isExtensionServerAt(baseUrl, timeout: brief);
}

class MExtensionServerPlatform {
  static Future<void>? _iosStartOperation;
  static String? _iosActiveBaseUrl;

  /// Desktop: the start under way. A second start joins it: its plugin call
  /// would end the JVM the first is waiting for, and the first, giving up on
  /// it, would stop the second's.
  static Future<void>? _desktopStartOperation;

  /// Desktop only. The places that offer to start the server (the banner in
  /// Browse) listen to this rather than probing the port themselves.
  static final ValueNotifier<ExtensionServerPhase> phase = ValueNotifier(
    ExtensionServerPhase.unknown,
  );

  /// Waits for an extension-server start already under way to finish, without
  /// starting one or throwing. Loopback image loads await this so covers
  /// painted during app launch do not race the JVM coming up.
  static Future<void> waitForStartup({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final pending = isDesktop ? _desktopStartOperation : _iosStartOperation;
    if (pending == null) return;
    try {
      await pending.timeout(timeout);
    } catch (_) {}
  }

  static final _store = ExtensionServerStateStore();

  /// The server this run of the app started, while it runs.
  static ExtensionServerLaunchRecord? _ownLaunch;

  static bool _replacedLeftover = false;

  /// Whether a start has replaced a server left running by an earlier
  /// session since this was last asked: true once, for the one toast.
  static bool takeReplacedLeftover() {
    final replaced = _replacedLeftover;
    _replacedLeftover = false;
    return replaced;
  }

  final dynamic ref;
  MExtensionServerPlatform([this.ref]);

  Future<bool> check() => _check(_baseUrl);

  Future<bool> _check(String baseUrl) async {
    if (baseUrl == "http://127.0.0.1:0") return false;
    return isServerRunningAt(baseUrl, desktop: isDesktop);
  }

  /// [check], also told to [phase]. A start in progress keeps its phase: the
  /// server it is waiting for does not answer yet.
  Future<bool> refreshPhase() async {
    final running = await check();
    if (isDesktop && phase.value != ExtensionServerPhase.starting) {
      phase.value = running
          ? ExtensionServerPhase.running
          : ExtensionServerPhase.stopped;
    }
    return running;
  }

  /// What Settings shows on desktop: whether a server answers, on which
  /// port, who started it and from which file.
  Future<ExtensionServerStatus> status() async {
    if (!await refreshPhase()) return ExtensionServerStatus.stopped;
    return ExtensionServerStatus.resolve(
      running: true,
      address: Uri.tryParse(_baseUrl),
      record: await _store.read(),
      ownPid: pid,
      jarNow: await readJarStamp(
        settingsRepository.currentOrNull?.extensionServerPath,
      ),
    );
  }

  /// Stops the server from Settings, and says whether one still answers.
  /// Unlike [stopServer] this also ends a server an earlier session of the
  /// app left running, which the plugin no longer knows about. A server the
  /// app has no record of starting is left alone.
  Future<bool> stop() async {
    await stopServer();
    if (isDesktop && await check()) {
      final record = await _store.read();
      if (record != null &&
          record.isAt(Uri.tryParse(_baseUrl)) &&
          await stopLeftoverServer(record)) {
        await _store.clear();
      }
    }
    return refreshPhase();
  }

  /// Stops what the app started and starts the configured file, whatever
  /// still answers at the saved address: the way to apply a server file that
  /// was replaced by hand. Says whether the configured file is now running;
  /// a server the app could not stop still answering is not that.
  Future<bool> restart() async {
    // Not across a start under way, for the same reason starts are joined.
    await _desktopStartOperation;
    await stop();
    _ownLaunch = null;
    await _startServer(forceNew: true);
    return _ownLaunch != null;
  }

  /// The answer to the system's request to quit, once the server is stopped.
  /// Quitting is never held up for longer than [limit] and never fails:
  /// whatever [stop] does, the answer is to exit.
  static Future<AppExitResponse> stopForAppExit(
    Future<void> Function() stop, {
    Duration limit = const Duration(seconds: 2),
  }) async {
    try {
      await stop().timeout(limit);
    } catch (_) {
      stopOwnedServerNow();
    }
    return AppExitResponse.exit;
  }

  /// Signals the server this session started, without waiting for anything:
  /// for an exit that cannot wait on the plugin. The same command-line check
  /// as [stopLeftoverServer] guards it. The launch record stays, so a server
  /// that ignored the signal is replaced by the next launch.
  static void stopOwnedServerNow() {
    final launch = _ownLaunch;
    final serverProcess = launch?.pid;
    if (launch == null || serverProcess == null || Platform.isWindows) return;
    try {
      final result = Process.runSync('ps', [
        '-ww',
        '-p',
        '$serverProcess',
        '-o',
        'args=',
      ]);
      if (result.exitCode == 0 &&
          isServerCommand(
            '${result.stdout}'.trim(),
            jarPath: launch.jarPath,
            port: launch.port,
          )) {
        Process.killPid(serverProcess);
      }
    } catch (_) {}
  }

  Future<void> startServer({bool forceLocal = false}) {
    if (isDesktop) {
      return _desktopStartOperation ??= _startServer().whenComplete(() {
        _desktopStartOperation = null;
      });
    }
    if (!Platform.isIOS) return _startServer();

    return _iosStartOperation ??=
        _startServer(
          baseUrl: forceLocal
              ? _iosActiveBaseUrl ?? 'http://127.0.0.1:0'
              : null,
        ).whenComplete(() {
          _iosStartOperation = null;
        });
  }

  /// [forceNew] skips the "one already answers" shortcut, for a restart: the
  /// configured file is launched even beside a server the app cannot stop.
  Future<void> _startServer({String? baseUrl, bool forceNew = false}) async {
    if (isDesktop) phase.value = ExtensionServerPhase.starting;
    try {
      var isRunning =
          !forceNew &&
          (baseUrl == null ? await check() : await _check(baseUrl));
      if (isDesktop && !forceNew) isRunning = await _keepOrReplace(isRunning);
      if (!isRunning) {
        // Binding then immediately closing just to learn a free port number
        // is inherently racy: JVM startup takes real time, and on Windows
        // especially, another process can grab that exact port before our
        // server finishes binding to it. When that happens every request
        // silently goes to whatever unrelated service ended up on the port
        // instead - which has no idea what "/dalvik" means and answers with
        // something like a bare error, uniformly breaking every extension.
        // Verify the server that comes up is actually ours before trusting
        // the port, retrying with a fresh one a few times otherwise.
        String? localBaseUrl;
        int? launchedPort;
        String? launchedJar;
        for (var attempt = 0; attempt < 3 && localBaseUrl == null; attempt++) {
          final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final port = probe.port;
          await probe.close();
          if (isDesktop) {
            final settings = settingsRepository.currentOrNull;
            final jrePath = settings?.jrePath;
            final serverJarPath = settings?.extensionServerPath;
            if ((jrePath?.isEmpty ?? true) ||
                (serverJarPath?.isEmpty ?? true)) {
              return;
            }
            if (!await File(jrePath!).exists() ||
                !await File(serverJarPath!).exists()) {
              return;
            }
            await MExtensionServer().startServer(
              port,
              jvmPath: jrePath,
              serverJarPath: serverJarPath,
            );
            launchedJar = serverJarPath;
          } else {
            await MExtensionServer().startServer(port);
          }
          final candidateUrl = "http://127.0.0.1:$port";
          if (await _isOurServer(candidateUrl)) {
            localBaseUrl = candidateUrl;
            launchedPort = port;
          } else {
            try {
              await MExtensionServer().stopServer();
            } catch (_) {}
          }
        }
        if (localBaseUrl == null) return;
        if (Platform.isIOS) _iosActiveBaseUrl = localBaseUrl;
        if (ref != null) {
          ref.read(androidProxyServerStateProvider.notifier).set(localBaseUrl);
        } else {
          settingsRepository.update((s) => s.androidProxyServer = localBaseUrl);
        }
        if (launchedJar != null && launchedPort != null) {
          await _rememberLaunch(launchedPort, launchedJar);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        print(e);
      }
    } finally {
      if (isDesktop) {
        // Asked rather than assumed: the start gives up quietly when the
        // files are missing or the port was lost three times.
        var running = false;
        try {
          running = await check();
        } catch (_) {}
        phase.value = running
            ? ExtensionServerPhase.running
            : ExtensionServerPhase.stopped;
      }
    }
  }

  /// Desktop: whether the server that does or does not answer ([answers]) is
  /// used as it is. One the app recorded starting is stopped first when the
  /// app that started it is gone or the configured file has changed since;
  /// see [decideAtStart]. The plugins on macOS and Linux cannot do this:
  /// they only know the process of their own run.
  Future<bool> _keepOrReplace(bool answers) async {
    final record = await _store.read();
    if (record == null) return answers;
    final settings = settingsRepository.currentOrNull;
    final jrePath = settings?.jrePath ?? '';
    final jarNow = await readJarStamp(settings?.extensionServerPath);
    final processes = await listProcesses();
    // Where processes cannot be listed the app counts as alive, the answer
    // that stops nothing. On Windows that is also the true one: the plugin's
    // job object ends the server with the app.
    final appAlive =
        record.appPid == pid ||
        processes == null ||
        isAppCommand(processes[record.appPid], Platform.resolvedExecutable);
    final decision = decideAtStart(
      record: record,
      answers: answers,
      address: Uri.tryParse(_baseUrl),
      recordedAppAlive: appAlive,
      jarNow: jarNow,
      canStartConfigured:
          jarNow != null && jrePath.isNotEmpty && await File(jrePath).exists(),
    );
    switch (decision) {
      case ExtensionServerStartDecision.reuse:
        return true;
      case ExtensionServerStartDecision.start:
        // Nothing answers at the saved address, so the record is stale. Its
        // server may still run on its own port, if the address was changed
        // since; with its app gone, nobody else will stop it.
        if (!appAlive) await stopLeftoverServer(record);
        await _store.clear();
        return false;
      case ExtensionServerStartDecision.replace:
        if (!await stopLeftoverServer(record)) {
          // What could not be stopped is used as it is. Where processes can
          // be listed, that means it is not the recorded server after all
          // (the user's own, on the port the app's once had), so the record
          // goes; elsewhere it is ours still, and stays on record.
          if (processes != null) await _store.clear();
          return true;
        }
        await _store.clear();
        _replacedLeftover = record.appPid != pid;
        return false;
    }
  }

  Future<void> _rememberLaunch(int port, String jarPath) async {
    final jar = await readJarStamp(jarPath);
    final processes = await listProcesses();
    final launch = ExtensionServerLaunchRecord(
      port: port,
      pid: processes == null
          ? null
          : findServerPid(processes, jarPath: jarPath, port: port),
      jarPath: jarPath,
      jarSize: jar?.size ?? 0,
      jarModifiedMs: jar?.modifiedMs ?? 0,
      startedAtMs: DateTime.now().millisecondsSinceEpoch,
      appPid: pid,
    );
    _ownLaunch = launch;
    await _store.write(launch);
  }

  /// Confirms [baseUrl] is actually our extension server rather than some
  /// other service that happened to be handed the same port, by polling for
  /// the "/capabilities" marker unique to it while the JVM finishes starting.
  Future<bool> _isOurServer(String baseUrl) async {
    for (var i = 0; i < 20; i++) {
      if (await isExtensionServerAt(
        baseUrl,
        timeout: const Duration(milliseconds: 500),
      )) {
        return true;
      }
      await Future.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  Future<void> stopServer() async {
    try {
      if (Platform.isIOS) await _iosStartOperation;
      await MExtensionServer().stopServer();
      if (Platform.isIOS) _iosActiveBaseUrl = null;
      if (isDesktop && _ownLaunch != null) {
        // The plugin has seen its process out, so nothing is left for the
        // next launch to replace. When the stop failed or timed out instead,
        // the record stays and that launch deals with what is left.
        _ownLaunch = null;
        await _store.clear();
        phase.value = ExtensionServerPhase.stopped;
      }
    } catch (_) {}
  }

  Future<bool> checkLocalServer() async =>
      _iosActiveBaseUrl != null && await _check(_iosActiveBaseUrl!);

  String get _baseUrl => ref != null
      ? ref.read(androidProxyServerStateProvider) as String
      : (settingsRepository.currentOrNull?.androidProxyServer ??
            "http://127.0.0.1:8080");
}
