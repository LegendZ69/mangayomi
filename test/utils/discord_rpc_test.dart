import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/discord_rpc.dart';

void main() {
  test('an outgoing reader cannot reset a newer chapter presence', () async {
    final rpc = _RecordingDiscordRPC();
    final outgoingReader = rpc.beginReaderSession();
    final incomingReader = rpc.beginReaderSession();

    await rpc.endReaderSession(outgoingReader);

    expect(rpc.idleCalls, 0);

    await rpc.endReaderSession(incomingReader);

    expect(rpc.idleCalls, 1);
  });

  test('startup publishes the client only once it is initialised, and '
      'connects it', () async {
    addTearDown(() => discordRpc = null);
    final rpc = _StartupDiscordRPC();

    final started = startDiscordRpc(rpc);
    await Future<void>.delayed(Duration.zero);

    // The main screen asking now finds nothing to connect half-ready.
    expect(discordRpc, isNull);
    expect(rpc.connects, 0);

    rpc.initialised.complete();
    await started;

    expect(discordRpc, same(rpc));
    expect(rpc.connects, 1);
  });
}

class _RecordingDiscordRPC extends DiscordRPC {
  _RecordingDiscordRPC() : super(applicationId: 'test');

  int idleCalls = 0;

  @override
  Future<void> showIdleText() async {
    idleCalls++;
  }
}

class _StartupDiscordRPC extends DiscordRPC {
  _StartupDiscordRPC() : super(applicationId: 'test');

  final initialised = Completer<void>();
  int connects = 0;

  @override
  Future<void> initialize() => initialised.future;

  @override
  Future<void> connect([dynamic ref]) async {
    connects++;
  }
}
