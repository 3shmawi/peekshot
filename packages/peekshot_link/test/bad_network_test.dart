import 'dart:async';
import 'dart:math';

import 'package:peekshot_link/peekshot_link.dart';
import 'package:test/test.dart';

import 'world.dart';

/// HP and kills as a phone's screen would show them.
Map<String, (int hp, int kills)> screen(Phone p) {
  final hp = <String, int>{};
  final kills = <String, int>{};
  for (final m in p.got) {
    switch (m) {
      case WelcomeMessage(:final match?):
        for (final l in match.lives) {
          hp[l.playerId] = l.hp;
        }
        for (final s in match.score.players) {
          kills[s.playerId] = s.kills;
        }
      case MatchStartMessage(:final config):
        for (final x in p.roster) {
          hp[x.id] = config.maxHp;
          kills[x.id] = 0;
        }
      case DamageMessage(:final playerId, hp: final left):
        hp[playerId] = left;
      case RespawnMessage(:final playerId, hp: final full):
        hp[playerId] = full;
      case ScoreMessage(:final players):
        for (final s in players) {
          kills[s.playerId] = s.kills;
        }
      case _:
        break;
    }
  }
  return {for (final id in hp.keys) id: (hp[id]!, kills[id] ?? 0)};
}

void main() {
  for (final players in [4, 6, 8]) {
    for (final seed in [1, 2, 3]) {
      test('$players players, 15 % loss, duplicates, reordering and drops '
          'end with the same score everywhere (seed $seed)', () {
        inWorld(guests: players - 1, seed: seed, (w) {
          final random = Random(seed);
          w
            ..prepare()
            ..start(const MatchConfig(scoreLimit: 1000, respawnMs: 1000));
          w.network
            ..loss = 0.15
            ..duplication = 0.1
            ..delayMs = 10
            ..jitterMs = 80;
          for (var round = 0; round < 120; round++) {
            final shooter = w.phones[random.nextInt(players)];
            final target = w.phones[random.nextInt(players)];
            shooter.fire(
              target == shooter ? null : target,
              BodyPart.values[random.nextInt(3)],
            );
            if (round % 40 == 20) unawaited(w.network.cutAll());
            w.run(random.nextInt(500));
          }
          w.network
            ..loss = 0
            ..duplication = 0
            ..jitterMs = 0;
          w.run(15000);

          final truth = screen(w.phones.first);
          expect(truth, hasLength(players));
          expect(w.phones.first.all<HitMessage>().length, greaterThan(20));
          for (final p in w.phones) {
            expect(p.client.state, LinkState.connected);
            expect(screen(p), truth);
            // Each shot was answered exactly once.
            final ids = p.all<ShotResultMessage>().map((r) => r.shotId);
            expect(ids.toSet().length, ids.length);
            expect(
              p.all<ShotResultMessage>().map((r) => r.outcome),
              isNot(contains(ShotOutcome.duplicate)),
            );
            // Hits arrive in the same order on every phone.
            expect(
              p.all<HitMessage>().map((h) => h.toJson()).toList(),
              w.phones.first.all<HitMessage>().map((h) => h.toJson()).toList(),
            );
          }
        });
      });
    }
  }
}
