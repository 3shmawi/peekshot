import 'package:peekshot_link/peekshot_link.dart';
import 'package:test/test.dart';

void main() {
  const config = MatchConfig(countdownMs: 0, scoreLimit: 2);
  late Referee ref;
  var shotId = 0;

  setUp(() {
    shotId = 0;
    ref = Referee(
      config: config,
      now: 0,
      players: {'a': null, 'b': null, 'c': null},
    );
  });

  List<LinkMessage> fire(
    String shooter,
    String? target,
    int at, {
    BodyPart part = BodyPart.head,
    int? arrives,
    Referee? referee,
  }) => (referee ?? ref)
      .onShot(
        shooter,
        ShotMessage(
          shotId: ++shotId,
          firedAt: at,
          targetId: target,
          part: target == null ? null : part,
        ),
        arrives ?? at,
      )
      .map((o) => o.message)
      .toList();

  ShotOutcome outcome(List<LinkMessage> m) =>
      m.whereType<ShotResultMessage>().single.outcome;

  void kill(String shooter, String target, int at) {
    fire(shooter, target, at);
    fire(shooter, target, at + 1000);
    expect(
      fire(shooter, target, at + 2000).whereType<DeathMessage>(),
      hasLength(1),
    );
  }

  test('head 40, body 20, limb 10', () {
    final hp = [
      for (final (i, part) in BodyPart.values.indexed)
        fire(
          'a',
          'b',
          i * 1000,
          part: part,
        ).whereType<DamageMessage>().single.hp,
    ];
    expect(hp, [60, 40, 30]);
  });

  test('only the shooter hears the result; everyone hears the hit', () {
    final out = ref.onShot(
      'a',
      const ShotMessage(
        shotId: 1,
        firedAt: 5,
        targetId: 'b',
        part: BodyPart.limb,
      ),
      5,
    );
    expect(out.map((o) => (o.to, o.message.type)), [
      ('a', 'shotRes'),
      (null, 'hit'),
      (null, 'damage'),
    ]);
  });

  test('refuses what is not allowed', () {
    expect(outcome(fire('a', null, 0)), ShotOutcome.miss);
    expect(outcome(fire('a', 'b', 300)), ShotOutcome.cooldown);
    expect(outcome(fire('a', 'a', 1000)), ShotOutcome.invalidTarget);
    expect(outcome(fire('a', 'nobody', 2000)), ShotOutcome.invalidTarget);
    expect(outcome(fire('a', 'b', 9000, arrives: 3000)), ShotOutcome.badTime);
    expect(outcome(fire('a', 'b', 3000, arrives: 9000)), ShotOutcome.badTime);
    ref.setConnected('b', connected: false);
    expect(outcome(fire('a', 'b', 9000)), ShotOutcome.targetOffline);
    expect(fire('stranger', 'b', 9000), isEmpty);
    expect(ref.snapshot.lives.map((l) => l.hp), everyElement(100));
  });

  test('the same shot twice counts once', () {
    const shot = ShotMessage(
      shotId: 1,
      firedAt: 0,
      targetId: 'b',
      part: BodyPart.head,
    );
    ref.onShot('a', shot, 0);
    expect(
      ref.onShot('a', shot, 1000).single.message,
      isA<ShotResultMessage>().having(
        (r) => r.outcome,
        'outcome',
        ShotOutcome.duplicate,
      ),
    );
  });

  test('damage never goes below zero', () {
    fire('a', 'b', 0);
    fire('a', 'b', 1000);
    final last = fire('a', 'b', 2000).whereType<DamageMessage>().single;
    expect((last.amount, last.hp), (20, 0));
  });

  test('two players who fire together both hit', () {
    fire('b', 'a', 0);
    fire('b', 'a', 1000);
    kill('a', 'b', 0);
    // b pulled the trigger just before dying; the message came just after.
    expect(outcome(fire('b', 'a', 1990, arrives: 2050)), ShotOutcome.hit);
    expect(ref.snapshot.score.players.map((p) => p.kills), [1, 1, 0]);
  });

  test('the dead neither shoot nor get shot; then come back protected', () {
    kill('a', 'b', 0);
    expect(outcome(fire('b', 'a', 2100)), ShotOutcome.shooterDead);
    expect(outcome(fire('c', 'b', 2100)), ShotOutcome.targetDead);
    expect(ref.tick(6999), isEmpty);
    expect(
      ref.tick(7000).single.message,
      isA<RespawnMessage>().having((r) => r.hp, 'hp', 100),
    );
    expect(outcome(fire('c', 'b', 8999)), ShotOutcome.targetProtected);
    expect(outcome(fire('c', 'b', 9700)), ShotOutcome.hit);
    // A shot from before the respawn, arriving after it.
    expect(
      outcome(fire('b', 'c', 6900, arrives: 7100)),
      ShotOutcome.shooterDead,
    );
  });

  test('the score limit ends the match and later shots do nothing', () {
    kill('a', 'b', 0);
    fire('a', 'c', 3000);
    fire('a', 'c', 4000);
    final end = fire('a', 'c', 5000).whereType<MatchEndMessage>().single;
    expect(end.reason, EndReason.scoreLimit);
    expect(end.winnerIds, ['a']);
    expect(outcome(fire('b', 'a', 9000)), ShotOutcome.notRunning);
    expect(ref.tick(1 << 40), isEmpty);
  });

  test('time up: a draw has several winners, no kills has none', () {
    expect(
      (ref.tick(config.durationMs).single.message as MatchEndMessage).winnerIds,
      isEmpty,
    );
    ref = Referee(
      config: config,
      now: 0,
      players: {'a': null, 'b': null, 'c': null},
    );
    kill('a', 'c', 0);
    ref.tick(7000);
    kill('b', 'c', 9000);
    expect(
      (ref.tick(config.durationMs).single.message as MatchEndMessage).winnerIds,
      ['a', 'b'],
    );
  });

  test('before the countdown ends nothing counts', () {
    ref = Referee(
      config: const MatchConfig(countdownMs: 3000),
      now: 0,
      players: {'a': null, 'b': null},
    );
    expect(outcome(fire('a', 'b', 2999)), ShotOutcome.notRunning);
    expect(
      outcome(fire('a', 'b', 2999, arrives: 3001)),
      ShotOutcome.notRunning,
    );
    expect(outcome(fire('a', 'b', 3000)), ShotOutcome.hit);
  });

  group('teams', () {
    setUp(() {
      ref = Referee(
        config: const MatchConfig(
          countdownMs: 0,
          mode: GameMode.teamDeathmatch,
        ),
        now: 0,
        players: {'a': Team.a, 'b': Team.b, 'c': Team.a},
      );
    });

    test('no friendly fire', () {
      expect(outcome(fire('a', 'c', 0)), ShotOutcome.friendlyFire);
    });

    test('a team keeps the points of a player who left', () {
      kill('a', 'b', 0);
      final score = ref.removePlayer('a').single.message as ScoreMessage;
      expect((score.teamA, score.teamB), (1, 0));
      final end = ref.end(EndReason.hostEnded).single.message;
      expect((end as MatchEndMessage).winningTeam, Team.a);
      expect(end.winnerIds, ['c']);
    });

    test('an empty team ends the match', () {
      final end = ref.removePlayer('b').single.message as MatchEndMessage;
      expect(end.reason, EndReason.notEnoughPlayers);
    });
  });
}
