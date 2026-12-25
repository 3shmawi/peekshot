import 'dart:io';
import 'dart:typed_data';

import 'package:peekshot_link/peekshot_link.dart';
import 'package:test/test.dart';

/// Real sockets on this machine.
void main() {
  late WebSocketLinkServer server;
  late LinkHost host;
  late RoomInvite invite;
  final clients = <LinkClient>[];

  setUp(() async {
    server = await WebSocketLinkServer.bind(
      address: InternetAddress.loopbackIPv4,
    );
    invite = RoomInvite.create(
      addresses: const ['127.0.0.1'],
      port: server.port,
    );
    host = LinkHost(server: server, room: invite.room, secret: invite.secret);
  });

  tearDown(() async {
    for (final c in clients) {
      await c.leave();
    }
    clients.clear();
    await host.stop();
  });

  Future<LinkClient> join(String name, {LinkConnector? connector}) async {
    final client = LinkClient(
      connector: connector ?? webSocketConnector(invite),
      room: invite.room,
      secret: invite.secret,
      name: name,
    );
    clients.add(client);
    await client.connect();
    return client;
  }

  test('a match over real sockets, from joining to a hit', () async {
    final a = await join('A', connector: host.localConnector);
    final b = await join('B');
    for (final c in [a, b]) {
      c
        ..uploadSignature(
          SignatureUploadMessage(
            light: LightMode.day,
            bytes: Uint8List(maxSignatureBytes),
          ),
        )
        ..setReady(ready: true);
    }
    while (host.players.any((p) => !p.ready || p.lights.isEmpty)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final started = b.messages.firstWhere((m) => m is MatchStartMessage);
    expect(host.startMatch(const MatchConfig(countdownMs: 200)), isNull);
    await started;
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final victimFeels = a.messages.firstWhere((m) => m is DamageMessage);
    b.shoot(firedAt: b.localNow, targetId: a.playerId, part: BodyPart.head);
    expect((await victimFeels as DamageMessage).hp, 60);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(b.stats.samples, greaterThan(3));
  });

  test('finds the host behind the address that works', () async {
    final several = RoomInvite(
      addresses: const ['127.0.0.9', '127.0.0.1'],
      port: invite.port,
      room: invite.room,
      secret: invite.secret,
    );
    final c = await join('C', connector: webSocketConnector(several));
    expect(c.state, LinkState.connected);
  });

  test('refuses browsers and other paths', () async {
    final url = 'ws://127.0.0.1:${server.port}';
    await expectLater(
      WebSocket.connect('$url/link', headers: {'origin': 'http://evil'}),
      throwsA(isA<WebSocketException>()),
    );
    await expectLater(
      WebSocket.connect('$url/'),
      throwsA(isA<WebSocketException>()),
    );
  });

  test('an oversized message ends that connection, not the room', () async {
    final a = await join('A', connector: host.localConnector);
    final raw = await WebSocket.connect('ws://127.0.0.1:${server.port}/link');
    raw.add('x' * 200000);
    await raw.drain<void>().timeout(const Duration(seconds: 3));
    expect(a.state, LinkState.connected);
  });

  test('nobody listening is an error', () async {
    await host.stop();
    final c = LinkClient(
      connector: webSocketConnector(invite),
      room: invite.room,
      secret: invite.secret,
      name: 'X',
    );
    await expectLater(
      c.connect(),
      throwsA(
        isA<LinkException>().having(
          (e) => e.failure,
          'failure',
          LinkFailure.unreachable,
        ),
      ),
    );
  });
}
