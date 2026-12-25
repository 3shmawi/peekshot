import 'dart:async';
import 'dart:typed_data';

import 'package:peekshot_link/peekshot_link.dart';
import 'package:test/test.dart';

import 'world.dart';

void main() {
  group('joining', () {
    test('everyone sees everyone, and who the host is', () {
      inWorld((w) {
        for (final p in w.phones) {
          expect(p.client.state, LinkState.connected);
          expect(p.roster.map((x) => x.name), [
            'Host',
            'Guest 1',
            'Guest 2',
            'Guest 3',
          ]);
          expect(p.roster.where((x) => x.isHost).single.name, 'Host');
        }
      });
    });

    test('a wrong secret is refused and changes nothing', () {
      inWorld((w) {
        final stranger = w.join('Stranger', joinSecret: 'guess');
        w.run(3000);
        expect(stranger.error, LinkFailure.badInvite);
        expect(w.host.players, hasLength(4));
      });
    });

    test('a full room is refused', () {
      inWorld(maxPlayers: 4, (w) {
        final late = w.join('Late');
        w.run(3000);
        expect(late.error, LinkFailure.roomFull);
      });
    });

    test('nobody new joins a running match', () {
      inWorld((w) {
        w.prepare();
        expect(w.start(), isNull);
        final late = w.join('Late');
        w.run(3000);
        expect(late.error, LinkFailure.matchInProgress);
      });
    });

    test('same names stay apart, whatever the capitals', () {
      inWorld((w) {
        w
          ..join('guest 1')
          ..run(1000);
        expect(w.host.players.last.name, 'guest 1 2');
      });
    });

    test('an unreachable host ends in an error, not a hang', () {
      inWorld(guests: 1, (w) {
        w.network.down = true;
        final p = w.join('Lost');
        w.run(20000);
        expect(p.error, LinkFailure.unreachable);
        expect(p.client.state, LinkState.closed);
      });
    });

    test('silent connections are closed and cannot fill the host', () {
      inWorld(guests: 1, (w) {
        var closed = 0;
        for (var i = 0; i < 40; i++) {
          unawaited(
            w.network.connect().then(
              (c) => c.incoming.listen((_) {}, onDone: () => closed++),
            ),
          );
        }
        w.run(6000);
        expect(closed, 40);
        w
          ..join('Real')
          ..run(1000);
        expect(w.phones.last.client.state, LinkState.connected);
      });
    });
  });

  group('lobby', () {
    test('signatures reach the others, also those who join later', () {
      inWorld(guests: 2, (w) {
        w.phones[1].client.uploadSignature(
          SignatureUploadMessage(
            light: LightMode.day,
            bytes: Uint8List.fromList([1, 2, 3]),
          ),
        );
        w.run(500);
        final late = w.join('Late');
        w.run(1000);
        for (final p in [w.phones[0], w.phones[2], late]) {
          final s = p.all<PlayerSignatureMessage>().single;
          expect(s.playerId, w.phones[1].id);
          expect(s.bytes, [1, 2, 3]);
        }
        expect(w.phones[1].all<PlayerSignatureMessage>(), isEmpty);
      });
    });

    test('says what is missing before a match can start', () {
      inWorld(guests: 1, (w) {
        expect(w.start(), StartProblem.playerNotReady);
        for (final p in w.phones) {
          p.client.setReady(ready: true);
        }
        w.run(500);
        expect(w.start(), StartProblem.signatureMissing);
        w.prepare();
        expect(
          w.start(const MatchConfig(nightOps: true)),
          StartProblem.signatureMissing,
        );
        expect(w.start(), isNull);
        expect(w.start(), StartProblem.alreadyRunning);
      });
    });

    test('one player alone, or one team alone, cannot start', () {
      inWorld(guests: 0, (w) {
        w.prepare();
        expect(w.start(), StartProblem.notEnoughPlayers);
      });
      inWorld(guests: 1, (w) {
        w.prepare();
        for (final p in w.phones) {
          w.host.setTeam(p.id, Team.a);
        }
        expect(
          w.start(const MatchConfig(mode: GameMode.teamDeathmatch)),
          StartProblem.emptyTeam,
        );
      });
    });
  });

  group('clock', () {
    test('every phone knows the host time within a few ms', () {
      inWorld((w) {
        for (final p in w.phones) {
          expect((p.client.hostNow - w.now).abs(), lessThanOrEqualTo(2));
        }
      });
    });

    test('stays close on a slow, uneven network', () {
      inWorld((w) {
        w.network
          ..delayMs = 20
          ..jitterMs = 60;
        w.run(15000);
        for (final p in w.phones) {
          expect((p.client.hostNow - w.now).abs(), lessThan(40));
        }
        expect(w.phones[1].client.stats.rttPercentile(95), greaterThan(40));
      });
    });
  });

  group('drops', () {
    test('a short drop loses nothing and nobody', () {
      inWorld((w) {
        w
          ..prepare()
          ..start()
          ..network.down = true;
        unawaited(w.network.cutAll());
        w.run(1000);
        expect(w.phones[1].client.state, LinkState.reconnecting);
        // The host hits an offline player: refused. Its own shot at nobody
        // still counts as a miss.
        w.phones[0].fire(w.phones[1]);
        w.run(100);
        expect(w.phones[0].lastOutcome, ShotOutcome.targetOffline);

        w.network.down = false;
        w.run(5000);
        for (final p in w.phones) {
          expect(p.client.state, LinkState.connected);
        }
        expect(w.phones[1].all<WelcomeMessage>().last.match, isNotNull);
        w.phones[1].fire(w.phones[2], BodyPart.head);
        w.run(200);
        for (final p in w.phones) {
          expect(p.all<DamageMessage>().last.hp, 60);
        }
      });
    });

    test('messages sent while offline arrive once, in order', () {
      inWorld(guests: 1, (w) {
        w.network.down = true;
        unawaited(w.network.cutAll());
        w.run(500);
        w.phones[1].client
          ..setReady(ready: true)
          ..setReady(ready: false)
          ..setReady(ready: true);
        w.network.down = false;
        w.run(5000);
        expect(w.host.players.last.ready, isTrue);
      });
    });

    test('a shot stuck in a long drop is refused, not replayed', () {
      inWorld((w) {
        w
          ..prepare()
          ..start()
          ..network.down = true;
        unawaited(w.network.cutAll());
        w
          ..run(200)
          ..phones[1].fire(w.phones[0])
          ..run(4000)
          ..network.down = false
          ..run(5000);
        expect(w.phones[1].lastOutcome, ShotOutcome.badTime);
        expect(w.phones[0].all<HitMessage>(), isEmpty);
      });
    });

    test('a silent network counts as a drop, too', () {
      inWorld(guests: 1, (w) {
        w.network.loss = 1;
        w.run(5000);
        expect(w.phones[1].client.state, LinkState.reconnecting);
        expect(w.host.players.last.connected, isFalse);
        w.network.loss = 0;
        w.run(8000);
        expect(w.phones[1].client.state, LinkState.connected);
        expect(w.host.players.last.connected, isTrue);
      });
    });

    test('a player who stays away is removed and the match ends', () {
      inWorld(guests: 1, (w) {
        w
          ..prepare()
          ..start()
          ..network.down = true;
        unawaited(w.network.cutAll());
        w.run(25000);
        expect(w.host.players, hasLength(1));
        expect(
          w.phones[0].all<MatchEndMessage>().single.reason,
          EndReason.notEnoughPlayers,
        );
        expect(w.phones[1].client.failure, LinkFailure.hostLost);
      });
    });

    test('back after the place was given up: a clear reason', () {
      inWorld(guests: 1, (w) {
        final patient = w.join('Patient', reconnectWindowMs: 60000);
        w
          ..run(1000)
          ..network.down = true;
        unawaited(w.network.cutAll());
        w
          ..run(25000)
          ..network.down = false
          ..run(5000);
        expect(patient.client.failure, LinkFailure.sessionExpired);
      });
    });

    test('the host closing the room tells everyone at once', () {
      inWorld((w) {
        w
          ..prepare()
          ..start();
        unawaited(w.host.stop());
        w.run(200);
        for (final p in w.phones) {
          expect(p.client.failure, LinkFailure.hostLeft);
          expect(p.all<MatchEndMessage>(), hasLength(1));
        }
      });
    });

    test('leaving is immediate', () {
      inWorld((w) {
        unawaited(w.phones[2].client.leave());
        w.run(100);
        expect(
          w.phones[0].roster.map((p) => p.name),
          isNot(contains('Guest 2')),
        );
        expect(w.phones[2].client.failure, LinkFailure.left);
      });
    });
  });

  test('signatures are forgotten when the match ends', () {
    inWorld((w) {
      w
        ..prepare()
        ..start()
        ..host.endMatch()
        ..run(200);
      expect(w.host.players.expand((p) => p.lights), isEmpty);
      final late = w.join('Late');
      w.run(1000);
      expect(late.client.state, LinkState.connected);
      expect(late.all<PlayerSignatureMessage>(), isEmpty);
    });
  });
}
