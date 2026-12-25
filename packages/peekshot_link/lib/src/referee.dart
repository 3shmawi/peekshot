import 'dart:math';

import 'package:peekshot_link/src/messages.dart';

/// A message with its audience: one player, or everyone when `to` is null.
typedef Outgoing = ({String? to, LinkMessage message});

/// The rules of a match, run only on the host. Pure logic: the caller gives
/// the time and sends what it returns.
class Referee {
  new({
    required this.config,
    required int now,
    required Map<String, Team?> players,
  }) : startsAt = now + config.countdownMs,
       _players = {
         for (final MapEntry(key: id, value: team) in players.entries)
           id: _Fighter(id, team, config.maxHp),
       };

  /// A shot fired this long before the shooter died still counts, so two
  /// players who fire together hit each other.
  static const tradeWindowMs = 300;

  /// Clocks are only synced to a few ms.
  static const futureToleranceMs = 100;
  static const cooldownToleranceMs = 30;

  /// Older shots were stuck in a connection drop: nobody would understand
  /// the hit any more.
  static const maxShotAgeMs = 2000;

  final MatchConfig config;
  final int startsAt;
  final Map<String, _Fighter> _players;
  int _teamA = 0;
  int _teamB = 0;
  bool _ended = false;

  int get endsAt => startsAt + config.durationMs;
  bool get ended => _ended;

  MatchStartMessage get startMessage =>
      MatchStartMessage(config: config, startsAt: startsAt, endsAt: endsAt);

  MatchSnapshot get snapshot => MatchSnapshot(
    start: startMessage,
    lives: [
      for (final p in _players.values)
        LifeState(
          playerId: p.id,
          hp: p.hp,
          protectedUntil: p.protectedUntil,
          respawnAt: p.respawnAt,
        ),
    ],
    score: _score,
  );

  ScoreMessage get _score => ScoreMessage(
    players: [
      for (final p in _players.values)
        PlayerScore(
          playerId: p.id,
          kills: p.kills,
          deaths: p.deaths,
          team: p.team,
        ),
    ],
    teamA: _teamA,
    teamB: _teamB,
  );

  void setConnected(String playerId, {required bool connected}) =>
      _players[playerId]?.connected = connected;

  List<Outgoing> onShot(String shooterId, ShotMessage shot, int now) {
    final shooter = _players[shooterId];
    if (shooter == null) return const [];
    final outcome = _judge(shooter, shot, now);
    final result = (
      to: shooterId,
      message: ShotResultMessage(shotId: shot.shotId, outcome: outcome),
    );
    if (outcome != ShotOutcome.hit) return [result];

    final target = _players[shot.targetId]!;
    final part = shot.part!;
    final before = target.hp;
    target.hp = max(0, target.hp - part.damage);
    return [
      result,
      _all(HitMessage(shooterId: shooterId, targetId: target.id, part: part)),
      _all(
        DamageMessage(
          playerId: target.id,
          amount: before - target.hp,
          hp: target.hp,
        ),
      ),
      if (target.hp == 0) ..._kill(shooter, target, now),
    ];
  }

  ShotOutcome _judge(_Fighter shooter, ShotMessage shot, int now) {
    if (shot.shotId <= shooter.lastShotId) return ShotOutcome.duplicate;
    shooter.lastShotId = shot.shotId;
    final at = shot.firedAt;
    if (_ended || now < startsAt || at < startsAt || now >= endsAt) {
      return ShotOutcome.notRunning;
    }
    if (at > now + futureToleranceMs || at < now - maxShotAgeMs) {
      return ShotOutcome.badTime;
    }
    final diedAt = shooter.diedAt;
    final firedBeforeDying =
        diedAt != null && at <= diedAt && now - diedAt <= tradeWindowMs;
    if ((diedAt != null && !firedBeforeDying) || at < shooter.aliveSince) {
      return ShotOutcome.shooterDead;
    }
    if (shooter.lastShotAt case final last?
        when at - last < config.cooldownMs - cooldownToleranceMs) {
      return ShotOutcome.cooldown;
    }
    shooter.lastShotAt = at;

    if (shot.targetId == null) return ShotOutcome.miss;
    final target = _players[shot.targetId];
    if (target == null || target == shooter) return ShotOutcome.invalidTarget;
    if (config.mode == GameMode.teamDeathmatch && target.team == shooter.team) {
      return ShotOutcome.friendlyFire;
    }
    if (!target.connected) return ShotOutcome.targetOffline;
    if (target.diedAt != null) return ShotOutcome.targetDead;
    if (at < target.protectedUntil) return ShotOutcome.targetProtected;
    return ShotOutcome.hit;
  }

  List<Outgoing> _kill(_Fighter killer, _Fighter victim, int now) {
    killer.kills++;
    victim
      ..deaths += 1
      ..diedAt = now
      ..respawnAt = now + config.respawnMs;
    if (killer.team == Team.a) _teamA++;
    if (killer.team == Team.b) _teamB++;
    final best = config.mode == GameMode.teamDeathmatch
        ? max(_teamA, _teamB)
        : killer.kills;
    return [
      _all(
        DeathMessage(
          playerId: victim.id,
          killerId: killer.id,
          respawnAt: now + config.respawnMs,
        ),
      ),
      _all(_score),
      if (best >= config.scoreLimit) ...end(EndReason.scoreLimit),
    ];
  }

  /// Call often: respawns players and ends the match on time.
  List<Outgoing> tick(int now) {
    if (_ended) return const [];
    if (now >= endsAt) return end(EndReason.timeUp);
    final out = <Outgoing>[];
    for (final p in _players.values) {
      final respawnAt = p.respawnAt;
      if (respawnAt == null || now < respawnAt) continue;
      p
        ..hp = config.maxHp
        ..diedAt = null
        ..respawnAt = null
        ..aliveSince = now
        ..protectedUntil = now + config.protectionMs;
      out.add(
        _all(
          RespawnMessage(
            playerId: p.id,
            hp: p.hp,
            protectedUntil: p.protectedUntil,
          ),
        ),
      );
    }
    return out;
  }

  /// A player is gone for good. Their team keeps its points.
  List<Outgoing> removePlayer(String playerId) {
    if (_players.remove(playerId) == null || _ended) return const [];
    final enough = config.mode == GameMode.teamDeathmatch
        ? Team.values.every((t) => _players.values.any((p) => p.team == t))
        : _players.length >= 2;
    return enough ? [_all(_score)] : end(EndReason.notEnoughPlayers);
  }

  List<Outgoing> end(EndReason reason) {
    if (_ended) return const [];
    _ended = true;
    final score = _score;
    Team? team;
    var winners = <String>[];
    if (config.mode == GameMode.teamDeathmatch) {
      if (_teamA != _teamB) team = _teamA > _teamB ? Team.a : Team.b;
      winners = [
        for (final p in _players.values)
          if (p.team == team && team != null) p.id,
      ];
    } else {
      final best = _players.values.fold(0, (m, p) => max(m, p.kills));
      winners = [
        for (final p in _players.values)
          if (best > 0 && p.kills == best) p.id,
      ];
    }
    return [
      _all(
        MatchEndMessage(
          reason: reason,
          score: score,
          winnerIds: winners,
          winningTeam: team,
        ),
      ),
    ];
  }

  static Outgoing _all(LinkMessage message) => (to: null, message: message);
}

class _Fighter {
  new(this.id, this.team, this.hp);

  final String id;
  final Team? team;
  int hp;
  int kills = 0;
  int deaths = 0;
  int lastShotId = 0;
  int? lastShotAt;
  int aliveSince = 0;
  int protectedUntil = 0;

  /// Both set while the player is dead.
  int? diedAt;
  int? respawnAt;
  bool connected = true;
}
