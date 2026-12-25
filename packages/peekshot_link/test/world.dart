import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:peekshot_link/peekshot_link.dart';
import 'package:peekshot_link/testing.dart';

const room = 'ABCD';
const secret = 'secret-secret-secret-1';

/// A host with its own player and some guests, on a pretend network and a
/// pretend clock.
class World {
  new(this.async, {int guests = 3, int maxPlayers = 8, int seed = 1})
    : network = FaultyNetwork(seed: seed) {
    host = LinkHost(
      server: network,
      room: room,
      secret: secret,
      maxPlayers: maxPlayers,
      now: () => async.elapsed.inMilliseconds + 500000,
      random: Random(seed),
    );
    join('Host', connector: host.localConnector);
    for (var i = 1; i <= guests; i++) {
      join('Guest $i');
    }
    run(1000);
  }

  final FakeAsync async;
  final FaultyNetwork network;
  late final LinkHost host;
  final phones = <Phone>[];

  Phone join(
    String name, {
    LinkConnector? connector,
    String joinSecret = secret,
    int reconnectWindowMs = 20000,
  }) {
    // Every phone's clock starts somewhere else.
    final shift = 1000 + phones.length * 7777;
    final phone = Phone(
      LinkClient(
        connector: connector ?? network.connect,
        room: room,
        secret: joinSecret,
        reconnectWindowMs: reconnectWindowMs,
        name: name,
        now: () => async.elapsed.inMilliseconds + shift,
        random: Random(100 + phones.length),
      ),
    );
    phones.add(phone);
    return phone;
  }

  void run(int ms) => async.elapse(Duration(milliseconds: ms));

  int get now => async.elapsed.inMilliseconds + 500000;

  /// Everyone uploads a signature and is ready.
  void prepare({LightMode light = LightMode.day}) {
    for (final (i, p) in phones.indexed) {
      p.client
        ..uploadSignature(
          SignatureUploadMessage(light: light, bytes: Uint8List.fromList([i])),
        )
        ..setReady(ready: true);
    }
    run(1000);
  }

  /// Starts and waits until the countdown is over.
  StartProblem? start([MatchConfig config = const MatchConfig()]) {
    final problem = host.startMatch(config);
    run(config.countdownMs + 100);
    return problem;
  }

  void close() {
    for (final p in phones) {
      unawaited(p.client.leave());
    }
    unawaited(host.stop());
    run(1000);
  }
}

class Phone {
  new(this.client) {
    client.messages.listen(got.add);
    client.states.listen(states.add);
    unawaited(
      client.connect().then(
        (_) {},
        onError: (Object e) => error = (e as LinkException).failure,
      ),
    );
  }

  final LinkClient client;
  final got = <LinkMessage>[];
  final states = <LinkState>[];
  LinkFailure? error;

  String get id => client.playerId!;

  List<T> all<T extends LinkMessage>() => got.whereType<T>().toList();

  void fire([Phone? at, BodyPart part = BodyPart.body]) => client.shoot(
    firedAt: client.localNow,
    targetId: at?.id,
    part: at == null ? null : part,
  );

  ShotOutcome get lastOutcome => all<ShotResultMessage>().last.outcome;
  List<PlayerInfo> get roster => all<RosterMessage>().last.players;
}

void inWorld(
  void Function(World world) body, {
  int guests = 3,
  int maxPlayers = 8,
  int seed = 1,
}) => fakeAsync((async) {
  final world = World(
    async,
    guests: guests,
    maxPlayers: maxPlayers,
    seed: seed,
  );
  body(world);
  world.close();
});
