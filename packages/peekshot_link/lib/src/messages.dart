import 'dart:convert';
import 'dart:typed_data';

import 'package:peekshot_link/peekshot_link.dart' show LinkClient;
import 'package:peekshot_link/src/client.dart' show LinkClient;
import 'package:peekshot_link/src/errors.dart';
import 'package:peekshot_link/src/json_reader.dart';

/// Raise it when a change would confuse an older app: phones with different
/// versions refuse to play together and ask for an update.
const linkProtocolVersion = 1;

/// Largest clothing signature a phone may send.
const int maxSignatureBytes = 32 * 1024;

const maxNameLength = 20;

enum GameMode { ffa, teamDeathmatch }

enum Team { a, b }

enum LightMode { day, night }

enum BodyPart {
  head(40),
  body(20),
  limb(10);

  new(this.damage);

  final int damage;
}

/// What the host decided about a shot.
enum ShotOutcome {
  hit,
  miss,
  notRunning,
  duplicate,
  badTime,
  shooterDead,
  cooldown,
  invalidTarget,
  friendlyFire,
  targetOffline,
  targetDead,
  targetProtected,
}

enum EndReason { scoreLimit, timeUp, notEnoughPlayers, hostEnded }

/// Everything phones say to each other. All times are the host's clock in
/// milliseconds ([LinkClient.hostNow] converts).
sealed class LinkMessage {
  const new();

  /// Name on the wire. Never change one without a new protocol version.
  String get type;

  /// Delivered exactly once and in order, also across a reconnect. The others
  /// may be lost: a newer one always follows.
  bool get reliable => true;

  Map<String, Object?> toJson();

  static LinkMessage fromJson(String type, JsonReader d) => switch (type) {
    'hello' => HelloMessage._read(d),
    'join' => JoinMessage._read(d),
    'welcome' => WelcomeMessage._read(d),
    'reject' => RejectMessage._read(d),
    'leave' => const LeaveMessage(),
    'ready' => ReadyMessage._read(d),
    'roster' => RosterMessage._read(d),
    'sigUp' => SignatureUploadMessage._read(d),
    'sig' => PlayerSignatureMessage._read(d),
    'start' => MatchStartMessage._read(d),
    'shot' => ShotMessage._read(d),
    'shotRes' => ShotResultMessage._read(d),
    'hit' => HitMessage._read(d),
    'damage' => DamageMessage._read(d),
    'death' => DeathMessage._read(d),
    'respawn' => RespawnMessage._read(d),
    'score' => ScoreMessage._read(d),
    'end' => MatchEndMessage._read(d),
    'ping' => PingMessage._read(d),
    'pong' => PongMessage._read(d),
    'ack' => const AckMessage(),
    _ => throw const LinkFormatException('type'),
  };
}

/// Trims, drops control and text-direction characters (they could disguise
/// one player as another) and cuts long names. Empty when nothing is left.
String cleanPlayerName(String raw) {
  final cleaned = raw
      .replaceAll(
        RegExp(
          '[\u0000-\u001F\u007F-\u009F\u200B\u200E\u200F'
          '\u2028-\u202E\u2060-\u206F\uFEFF]',
        ),
        '',
      )
      .trim();
  return String.fromCharCodes(cleaned.runes.take(maxNameLength)).trim();
}

// --- Connection -----------------------------------------------------------

/// Host → client, first message, before any key exists.
class HelloMessage extends LinkMessage {
  const new({required this.version, required this.nonce});

  factory _read(JsonReader d) =>
      HelloMessage(version: d.integer('v', max: 9999), nonce: d.string('n'));

  final int version;
  final String nonce;

  @override
  String get type => 'hello';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => {'v': version, 'n': nonce};
}

/// Client → host: joins the room, or comes back after a drop.
class JoinMessage extends LinkMessage {
  const new({
    required this.version,
    required this.room,
    required this.nonce,
    required this.clientId,
    required this.name,
    required this.resume,
    required this.received,
  });

  factory _read(JsonReader d) => JoinMessage(
    version: d.integer('v', max: 9999),
    room: d.string('r'),
    nonce: d.string('n'),
    clientId: d.string('c'),
    name: d.string('p', maxLength: 200),
    resume: d.boolean('b'),
    received: d.integer('g'),
  );

  final int version;
  final String room;
  final String nonce;

  /// Random, known only to this phone and the host: it proves that a
  /// reconnecting phone is the same player.
  final String clientId;
  final String name;

  /// The phone was in the room before, so the host must know it.
  final bool resume;

  /// Last reliable message this phone got; the host resends the later ones.
  final int received;

  @override
  String get type => 'join';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => {
    'v': version,
    'r': room,
    'n': nonce,
    'c': clientId,
    'p': name,
    'b': resume,
    'g': received,
  };
}

/// Host → client: you're in.
class WelcomeMessage extends LinkMessage {
  const new({
    required this.playerId,
    required this.received,
    required this.players,
    this.match,
  });

  factory _read(JsonReader d) => WelcomeMessage(
    playerId: d.string('i'),
    received: d.integer('g'),
    players: d.list('p', PlayerInfo._read),
    match: d.has('m') ? MatchSnapshot._read(d.object('m')) : null,
  );

  final String playerId;
  final int received;
  final List<PlayerInfo> players;

  /// The running match, for a phone that comes back in the middle of one.
  final MatchSnapshot? match;

  @override
  String get type => 'welcome';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => {
    'i': playerId,
    'g': received,
    'p': [for (final p in players) p.toJson()],
    if (match case final match?) 'm': match.toJson(),
  };
}

/// Host → client: you can't join.
class RejectMessage extends LinkMessage {
  const new(this.reason);

  factory _read(JsonReader d) =>
      RejectMessage(d.oneOf('r', LinkFailure.values));

  final LinkFailure reason;

  @override
  String get type => 'reject';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => {'r': reason.name};
}

/// Either side leaves on purpose. From the host it closes the room.
class LeaveMessage extends LinkMessage {
  const new();

  @override
  String get type => 'leave';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => const {};
}

/// Client → host heartbeat. Also measures the round trip and syncs the clock.
class PingMessage extends LinkMessage {
  const new(this.sentAt);

  factory _read(JsonReader d) => PingMessage(d.integer('t'));

  /// The client's own clock.
  final int sentAt;

  @override
  String get type => 'ping';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => {'t': sentAt};
}

class PongMessage extends LinkMessage {
  const new({required this.sentAt, required this.hostTime});

  factory _read(JsonReader d) =>
      PongMessage(sentAt: d.integer('t'), hostTime: d.integer('h'));

  final int sentAt;
  final int hostTime;

  @override
  String get type => 'pong';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => {'t': sentAt, 'h': hostTime};
}

/// Only carries the frame's "received up to" number.
class AckMessage extends LinkMessage {
  const new();

  @override
  String get type => 'ack';
  @override
  bool get reliable => false;
  @override
  Map<String, Object?> toJson() => const {};
}

// --- Lobby ----------------------------------------------------------------

class PlayerInfo {
  const new({
    required this.id,
    required this.name,
    required this.isHost,
    required this.ready,
    required this.connected,
    required this.lights,
    this.team,
  });

  factory _read(JsonReader d) => PlayerInfo(
    id: d.string('i'),
    name: d.string('n', maxLength: 200),
    isHost: d.boolean('h'),
    ready: d.boolean('r'),
    connected: d.boolean('c'),
    lights: {
      if (d.boolean('sd')) LightMode.day,
      if (d.boolean('sn')) LightMode.night,
    },
    team: d.oneOfOrNull('t', Team.values),
  );

  final String id;
  final String name;
  final bool isHost;
  final bool ready;
  final bool connected;

  /// Light conditions this player's clothing signature exists for.
  final Set<LightMode> lights;
  final Team? team;

  Map<String, Object?> toJson() => {
    'i': id,
    'n': name,
    'h': isHost,
    'r': ready,
    'c': connected,
    'sd': lights.contains(LightMode.day),
    'sn': lights.contains(LightMode.night),
    if (team case final team?) 't': team.name,
  };
}

/// Host → all: who is in the room, sent whole on every change.
class RosterMessage extends LinkMessage {
  const new(this.players);

  factory _read(JsonReader d) => RosterMessage(d.list('p', PlayerInfo._read));

  final List<PlayerInfo> players;

  @override
  String get type => 'roster';
  @override
  Map<String, Object?> toJson() => {
    'p': [for (final p in players) p.toJson()],
  };
}

class ReadyMessage extends LinkMessage {
  const new({required this.ready});

  factory _read(JsonReader d) => ReadyMessage(ready: d.boolean('r'));

  final bool ready;

  @override
  String get type => 'ready';
  @override
  Map<String, Object?> toJson() => {'r': ready};
}

Uint8List _readSignature(JsonReader d) {
  try {
    final bytes = base64.decode(
      d.string('b', maxLength: maxSignatureBytes * 4 ~/ 3 + 4),
    );
    if (bytes.isEmpty || bytes.length > maxSignatureBytes) {
      throw const LinkFormatException('b');
    }
    return bytes;
  } on FormatException {
    throw const LinkFormatException('b');
  }
}

/// Client → host: this player's clothing signature. The bytes are the
/// app's business; they never hold a camera image.
class SignatureUploadMessage extends LinkMessage {
  const new({required this.light, required this.bytes});

  factory _read(JsonReader d) => SignatureUploadMessage(
    light: d.oneOf('l', LightMode.values),
    bytes: _readSignature(d),
  );

  final LightMode light;
  final Uint8List bytes;

  @override
  String get type => 'sigUp';
  @override
  Map<String, Object?> toJson() => {'l': light.name, 'b': base64.encode(bytes)};
}

/// Host → everyone else: how to recognise [playerId]. Keep it in memory only
/// and drop it when the match ends or the room closes.
class PlayerSignatureMessage extends LinkMessage {
  const new({required this.playerId, required this.light, required this.bytes});

  factory _read(JsonReader d) => PlayerSignatureMessage(
    playerId: d.string('i'),
    light: d.oneOf('l', LightMode.values),
    bytes: _readSignature(d),
  );

  final String playerId;
  final LightMode light;
  final Uint8List bytes;

  @override
  String get type => 'sig';
  @override
  Map<String, Object?> toJson() => {
    'i': playerId,
    'l': light.name,
    'b': base64.encode(bytes),
  };
}

// --- Match ----------------------------------------------------------------

class MatchConfig {
  const new({
    this.mode = GameMode.ffa,
    this.nightOps = false,
    this.durationMs = 5 * 60 * 1000,
    this.scoreLimit = 15,
    this.maxHp = 100,
    this.cooldownMs = 600,
    this.respawnMs = 5000,
    this.protectionMs = 2000,
    this.countdownMs = 5000,
  });

  factory _read(JsonReader d) => MatchConfig(
    mode: d.oneOf('m', GameMode.values),
    nightOps: d.boolean('n'),
    durationMs: d.integer('d', min: 1),
    scoreLimit: d.integer('s', min: 1),
    maxHp: d.integer('h', min: 1),
    cooldownMs: d.integer('c'),
    respawnMs: d.integer('r'),
    protectionMs: d.integer('p'),
    countdownMs: d.integer('k'),
  );

  final GameMode mode;
  final bool nightOps;
  final int durationMs;

  /// Kills by one player (FFA) or by a team that end the match.
  final int scoreLimit;
  final int maxHp;
  final int cooldownMs;
  final int respawnMs;

  /// After a respawn a player can't be hit for this long.
  final int protectionMs;
  final int countdownMs;

  LightMode get light => nightOps ? LightMode.night : LightMode.day;

  Map<String, Object?> toJson() => {
    'm': mode.name,
    'n': nightOps,
    'd': durationMs,
    's': scoreLimit,
    'h': maxHp,
    'c': cooldownMs,
    'r': respawnMs,
    'p': protectionMs,
    'k': countdownMs,
  };
}

class MatchStartMessage extends LinkMessage {
  const new({
    required this.config,
    required this.startsAt,
    required this.endsAt,
  });

  factory _read(JsonReader d) => MatchStartMessage(
    config: MatchConfig._read(d.object('c')),
    startsAt: d.integer('s'),
    endsAt: d.integer('e'),
  );

  final MatchConfig config;
  final int startsAt;
  final int endsAt;

  @override
  String get type => 'start';
  @override
  Map<String, Object?> toJson() => {
    'c': config.toJson(),
    's': startsAt,
    'e': endsAt,
  };
}

/// Client → host: I fired. [targetId] and [part] are null when the phone saw
/// nobody, or wasn't sure who it was.
class ShotMessage extends LinkMessage {
  const new({
    required this.shotId,
    required this.firedAt,
    this.targetId,
    this.part,
  });

  factory _read(JsonReader d) {
    final targetId = d.stringOrNull('i');
    final part = d.oneOfOrNull('p', BodyPart.values);
    if ((targetId == null) != (part == null)) {
      throw const LinkFormatException('p');
    }
    return ShotMessage(
      shotId: d.integer('n', min: 1),
      firedAt: d.integer('t'),
      targetId: targetId,
      part: part,
    );
  }

  /// Counts up from 1 for each player.
  final int shotId;

  /// When the trigger was pressed.
  final int firedAt;
  final String? targetId;
  final BodyPart? part;

  @override
  String get type => 'shot';
  @override
  Map<String, Object?> toJson() => {
    'n': shotId,
    't': firedAt,
    'i': ?targetId,
    if (part case final part?) 'p': part.name,
  };
}

/// Host → shooter only.
class ShotResultMessage extends LinkMessage {
  const new({required this.shotId, required this.outcome});

  factory _read(JsonReader d) => ShotResultMessage(
    shotId: d.integer('n', min: 1),
    outcome: d.oneOf('o', ShotOutcome.values),
  );

  final int shotId;
  final ShotOutcome outcome;

  @override
  String get type => 'shotRes';
  @override
  Map<String, Object?> toJson() => {'n': shotId, 'o': outcome.name};
}

/// Host → all: a confirmed hit, for feedback and the kill feed.
class HitMessage extends LinkMessage {
  const new({
    required this.shooterId,
    required this.targetId,
    required this.part,
  });

  factory _read(JsonReader d) => HitMessage(
    shooterId: d.string('s'),
    targetId: d.string('i'),
    part: d.oneOf('p', BodyPart.values),
  );

  final String shooterId;
  final String targetId;
  final BodyPart part;

  @override
  String get type => 'hit';
  @override
  Map<String, Object?> toJson() => {
    's': shooterId,
    'i': targetId,
    'p': part.name,
  };
}

/// Host → all: a player's new HP.
class DamageMessage extends LinkMessage {
  const new({required this.playerId, required this.amount, required this.hp});

  factory _read(JsonReader d) => DamageMessage(
    playerId: d.string('i'),
    amount: d.integer('a'),
    hp: d.integer('h'),
  );

  final String playerId;
  final int amount;
  final int hp;

  @override
  String get type => 'damage';
  @override
  Map<String, Object?> toJson() => {'i': playerId, 'a': amount, 'h': hp};
}

class DeathMessage extends LinkMessage {
  const new({
    required this.playerId,
    required this.killerId,
    required this.respawnAt,
  });

  factory _read(JsonReader d) => DeathMessage(
    playerId: d.string('i'),
    killerId: d.string('k'),
    respawnAt: d.integer('r'),
  );

  final String playerId;
  final String killerId;
  final int respawnAt;

  @override
  String get type => 'death';
  @override
  Map<String, Object?> toJson() => {
    'i': playerId,
    'k': killerId,
    'r': respawnAt,
  };
}

class RespawnMessage extends LinkMessage {
  const new({
    required this.playerId,
    required this.hp,
    required this.protectedUntil,
  });

  factory _read(JsonReader d) => RespawnMessage(
    playerId: d.string('i'),
    hp: d.integer('h', min: 1),
    protectedUntil: d.integer('p'),
  );

  final String playerId;
  final int hp;
  final int protectedUntil;

  @override
  String get type => 'respawn';
  @override
  Map<String, Object?> toJson() => {
    'i': playerId,
    'h': hp,
    'p': protectedUntil,
  };
}

class PlayerScore {
  const new({
    required this.playerId,
    required this.kills,
    required this.deaths,
    this.team,
  });

  factory _read(JsonReader d) => PlayerScore(
    playerId: d.string('i'),
    kills: d.integer('k'),
    deaths: d.integer('d'),
    team: d.oneOfOrNull('t', Team.values),
  );

  final String playerId;
  final int kills;
  final int deaths;
  final Team? team;

  Map<String, Object?> toJson() => {
    'i': playerId,
    'k': kills,
    'd': deaths,
    if (team case final team?) 't': team.name,
  };
}

/// Host → all: the whole scoreboard. Team scores include players who left.
class ScoreMessage extends LinkMessage {
  const new({required this.players, required this.teamA, required this.teamB});

  factory _read(JsonReader d) => ScoreMessage(
    players: d.list('p', PlayerScore._read),
    teamA: d.integer('a'),
    teamB: d.integer('b'),
  );

  final List<PlayerScore> players;
  final int teamA;
  final int teamB;

  @override
  String get type => 'score';
  @override
  Map<String, Object?> toJson() => {
    'p': [for (final p in players) p.toJson()],
    'a': teamA,
    'b': teamB,
  };
}

/// Host → all: the match is over; drop every clothing signature now.
/// More than one winner is a draw; none means nobody scored.
class MatchEndMessage extends LinkMessage {
  const new({
    required this.reason,
    required this.score,
    required this.winnerIds,
    this.winningTeam,
  });

  factory _read(JsonReader d) => MatchEndMessage(
    reason: d.oneOf('r', EndReason.values),
    score: ScoreMessage._read(d.object('s')),
    winnerIds: d.list('w', (w) => w.string('i')),
    winningTeam: d.oneOfOrNull('t', Team.values),
  );

  final EndReason reason;
  final ScoreMessage score;
  final List<String> winnerIds;
  final Team? winningTeam;

  @override
  String get type => 'end';
  @override
  Map<String, Object?> toJson() => {
    'r': reason.name,
    's': score.toJson(),
    'w': [
      for (final id in winnerIds) {'i': id},
    ],
    if (winningTeam case final team?) 't': team.name,
  };
}

class LifeState {
  const new({
    required this.playerId,
    required this.hp,
    required this.protectedUntil,
    this.respawnAt,
  });

  factory _read(JsonReader d) => LifeState(
    playerId: d.string('i'),
    hp: d.integer('h'),
    protectedUntil: d.integer('p'),
    respawnAt: d.integerOrNull('r'),
  );

  final String playerId;
  final int hp;
  final int protectedUntil;

  /// Set while the player is dead.
  final int? respawnAt;

  Map<String, Object?> toJson() => {
    'i': playerId,
    'h': hp,
    'p': protectedUntil,
    'r': ?respawnAt,
  };
}

/// The whole match state at one moment.
class MatchSnapshot {
  const new({required this.start, required this.lives, required this.score});

  factory _read(JsonReader d) => MatchSnapshot(
    start: MatchStartMessage._read(d.object('m')),
    lives: d.list('l', LifeState._read),
    score: ScoreMessage._read(d.object('s')),
  );

  final MatchStartMessage start;
  final List<LifeState> lives;
  final ScoreMessage score;

  Map<String, Object?> toJson() => {
    'm': start.toJson(),
    'l': [for (final life in lives) life.toJson()],
    's': score.toJson(),
  };
}
