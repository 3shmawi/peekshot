// Measures the round trip between two devices on the same network.
//
//   dart run bin/rtt.dart host              prints the invite
//   dart run bin/rtt.dart join '<invite>' [seconds]
//   dart run bin/rtt.dart self [seconds]    both ends on this machine
import 'dart:io';

import 'package:peekshot_link/peekshot_link.dart';

Future<void> main(List<String> args) async {
  switch (args) {
    case ['host']:
      final (_, invite) = await _host(await findHostAddresses());
      stdout.writeln(invite.encode());
    case ['join', final code, ...final rest]:
      await _measure(RoomInvite.parse(code), _seconds(rest));
      exit(0);
    case ['self', ...final rest]:
      final (host, invite) = await _host(['127.0.0.1']);
      await _measure(invite, _seconds(rest));
      await host.stop();
      exit(0);
    case _:
      stderr.writeln("usage: rtt.dart host | join '<invite>' [s] | self [s]");
      exit(64);
  }
}

int _seconds(List<String> rest) =>
    rest.isEmpty ? 30 : int.tryParse(rest.first) ?? 30;

Future<(LinkHost, RoomInvite)> _host(List<String> addresses) async {
  final server = await WebSocketLinkServer.bind();
  final invite = RoomInvite.create(addresses: addresses, port: server.port);
  return (
    LinkHost(server: server, room: invite.room, secret: invite.secret),
    invite,
  );
}

Future<void> _measure(RoomInvite invite, int seconds) async {
  final client = LinkClient(
    connector: webSocketConnector(invite),
    room: invite.room,
    secret: invite.secret,
    name: 'RTT',
    heartbeatMs: 100,
  );
  await client.connect();
  await Future<void>.delayed(Duration(seconds: seconds));
  stdout.writeln(client.stats);
  await client.leave();
}
