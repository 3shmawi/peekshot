import 'dart:async';
import 'dart:math';

import 'package:peekshot_link/src/errors.dart';
import 'package:peekshot_link/src/frame.dart';
import 'package:peekshot_link/src/messages.dart';
import 'package:peekshot_link/src/random_id.dart';
import 'package:peekshot_link/src/referee.dart';
import 'package:peekshot_link/src/reliable.dart';
import 'package:peekshot_link/src/transport.dart';

/// Why the match can't start yet.
enum StartProblem {
  alreadyRunning,
  notEnoughPlayers,
  playerOffline,
  playerNotReady,
  signatureMissing,
  emptyTeam,
}

/// The room: runs on one phone and decides everything. Phones only report
/// what they saw; the [Referee] here turns it into hits and scores.
class LinkHost {
  new({
    required this._server,
    required this.room,
    required this._secret,
    NowMs? now,
    Random? random,
    this.maxPlayers = 8,
    this.silenceMs = 3500,
    this.graceMs = 20000,
    this.joinTimeoutMs = 5000,
  }) : _now = now ?? monotonicClock(),
       _random = random ?? Random.secure() {
    _connections = _server.connections.listen(_accept);
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  /// Phones that connected but haven't joined yet. A stranger can't fill
  /// the host's memory with idle connections.
  static const _maxWaiting = 16;

  final LinkServer _server;
  final String room;
  final String _secret;
  final NowMs _now;
  final Random _random;
  final int maxPlayers;

  /// No word from a phone for this long counts as a drop.
  final int silenceMs;

  /// A dropped player keeps their place for this long.
  final int graceMs;
  final int joinTimeoutMs;

  late final StreamSubscription<LinkChannel> _connections;
  late final Timer _ticker;
  final _waiting = <_Connection>{};
  final _players = <String, _Player>{};
  Referee? _match;
  int _nextId = 1;
  bool _stopped = false;

  bool get matchRunning => _match != null;

  List<PlayerInfo> get players => [for (final p in _players.values) p.info];

  /// Connects the player on this very phone, without any network.
  LinkConnector get localConnector => () async {
    if (_stopped) throw const LinkException(LinkFailure.hostLeft);
    final (mine, theirs) = directChannel();
    _accept(mine, isLocal: true);
    return theirs;
  };

  /// Puts a player in a team (lobby only).
  void setTeam(String playerId, Team? team) {
    final player = _players[playerId];
    if (player == null || matchRunning) return;
    player.team = team;
    _sendRoster();
  }

  /// Starts the countdown, or says what's missing. In team mode, players
  /// without a team go to the smaller one.
  StartProblem? startMatch(MatchConfig config) {
    if (matchRunning) return StartProblem.alreadyRunning;
    final all = _players.values;
    if (all.length < 2) return StartProblem.notEnoughPlayers;
    if (all.any((p) => p.connection == null)) return StartProblem.playerOffline;
    if (all.any((p) => !p.ready)) return StartProblem.playerNotReady;
    if (all.any((p) => !p.signatures.containsKey(config.light))) {
      return StartProblem.signatureMissing;
    }
    if (config.mode == GameMode.teamDeathmatch) {
      int size(Team team) => all.where((p) => p.team == team).length;
      for (final p in all.where((p) => p.team == null)) {
        p.team = size(Team.a) <= size(Team.b) ? Team.a : Team.b;
      }
      if (Team.values.any((t) => size(t) == 0)) return StartProblem.emptyTeam;
      _sendRoster();
    }
    final match = Referee(
      config: config,
      now: _now(),
      players: {
        for (final p in all)
          p.id: config.mode == GameMode.teamDeathmatch ? p.team : null,
      },
    );
    _match = match;
    _broadcast(match.startMessage);
    return null;
  }

  void endMatch() => _dispatch(_match?.end(EndReason.hostEnded) ?? const []);

  /// Closes the room for everyone and forgets every signature.
  Future<void> stop() async {
    if (_stopped) return;
    endMatch();
    _stopped = true;
    _ticker.cancel();
    _broadcast(const LeaveMessage());
    for (final c in [
      ..._waiting,
      for (final p in _players.values) ?p.connection,
    ]) {
      unawaited(c.channel.close());
    }
    _waiting.clear();
    _players.clear();
    await _connections.cancel();
    await _server.close();
  }

  void _accept(LinkChannel channel, {bool isLocal = false}) {
    if (_stopped || (!isLocal && _waiting.length >= _maxWaiting)) {
      unawaited(channel.close());
      return;
    }
    final connection = _Connection(
      channel,
      isLocal: isLocal,
      nonce: randomId(_random),
      openedAt: _now(),
    );
    _waiting.add(connection);
    channel.incoming.listen(
      (text) => _onText(connection, text),
      onError: (Object _) {},
      onDone: () => _onDone(connection),
    );
    channel.send(
      FrameCodec.encodeOpen(
        Frame(
          HelloMessage(version: linkProtocolVersion, nonce: connection.nonce),
        ),
      ),
    );
  }

  void _onDone(_Connection connection) {
    _waiting.remove(connection);
    final player = connection.player;
    if (player != null && identical(player.connection, connection)) {
      _dropped(player);
    }
  }

  void _onText(_Connection connection, String text) {
    if (_stopped) return;
    final player = connection.player;
    try {
      if (player == null) {
        if (_waiting.contains(connection)) _onJoin(connection, text);
        return;
      }
      if (!identical(player.connection, connection)) return;
      _onFrame(player, connection.fromClient!.open(text));
    } on LinkFormatException {
      // Before joining: not one of ours. After: one bad message is ignored.
      if (player == null) _refuse(connection, LinkFailure.badInvite);
    }
  }

  void _refuse(_Connection connection, LinkFailure reason) {
    final frame = Frame(RejectMessage(reason));
    connection.channel.send(
      connection.toClient?.seal(frame) ?? FrameCodec.encodeOpen(frame),
    );
    _waiting.remove(connection);
    unawaited(connection.channel.close());
  }

  void _onJoin(_Connection connection, String text) {
    final claimed = FrameCodec.decodeOpen(FrameCodec.unverifiedPayload(text))
        .message;
    if (claimed is! JoinMessage) throw const LinkFormatException('join');
    if (claimed.version != linkProtocolVersion) {
      return _refuse(connection, LinkFailure.versionMismatch);
    }
    FrameCodec codec({required bool toHost}) => FrameCodec.derive(
      secret: _secret,
      hostNonce: connection.nonce,
      clientNonce: claimed.nonce,
      toHost: toHost,
    );
    final fromClient = codec(toHost: true);
    // The first moment anything in the message can be trusted.
    final join = fromClient.open(text).message as JoinMessage;
    connection
      ..fromClient = fromClient
      ..toClient = codec(toHost: false);
    if (join.room != room) return _refuse(connection, LinkFailure.badInvite);

    var player = _players.values
        .where((p) => p.clientId == join.clientId)
        .firstOrNull;
    if (player == null) {
      if (join.resume) return _refuse(connection, LinkFailure.sessionExpired);
      if (matchRunning) {
        return _refuse(connection, LinkFailure.matchInProgress);
      }
      if (_players.length >= maxPlayers) {
        return _refuse(connection, LinkFailure.roomFull);
      }
      player = _Player(
        id: 'p${_nextId++}',
        clientId: join.clientId,
        name: _uniqueName(join.name),
        isHost: connection.isLocal,
        session: ReliableSession(_now),
      );
      for (final other in _players.values) {
        other.signatures.values.forEach(player.session.wrap);
      }
      _players[player.id] = player;
    }

    final old = player.connection;
    _waiting.remove(connection);
    connection.player = player;
    player
      ..connection = connection
      ..droppedAt = null
      ..lastHeard = _now()
      ..session.confirm(join.received);
    unawaited(old?.channel.close());
    _match?.setConnected(player.id, connected: true);
    _transmit(
      player,
      Frame(
        WelcomeMessage(
          playerId: player.id,
          received: player.session.received,
          players: players,
          match: _match?.snapshot,
        ),
      ),
    );
    for (final frame in player.session.resend(all: true)) {
      _transmit(player, frame);
    }
    _sendRoster();
  }

  String _uniqueName(String raw) {
    final cleaned = cleanPlayerName(raw);
    final base = cleaned.isEmpty ? 'Player' : cleaned;
    final taken = {for (final p in _players.values) p.name.toLowerCase()};
    var name = base;
    for (var n = 2; taken.contains(name.toLowerCase()); n++) {
      name = '$base $n';
    }
    return name;
  }

  void _onFrame(_Player player, Frame frame) {
    player.lastHeard = _now();
    final ready = player.session.receive(frame);
    if (frame.seq != null) _send(player, const AckMessage());
    for (final message in ready) {
      switch (message) {
        case PingMessage(:final sentAt):
          _send(player, PongMessage(sentAt: sentAt, hostTime: _now()));
        case ReadyMessage(:final ready):
          if (matchRunning || player.ready == ready) break;
          player.ready = ready;
          _sendRoster();
        case SignatureUploadMessage(:final light, :final bytes):
          if (matchRunning) break;
          final signature = PlayerSignatureMessage(
            playerId: player.id,
            light: light,
            bytes: bytes,
          );
          player.signatures[light] = signature;
          for (final other in _players.values) {
            if (other != player) _send(other, signature);
          }
          _sendRoster();
        case final ShotMessage shot:
          final match = _match;
          if (match == null) {
            _send(
              player,
              ShotResultMessage(
                shotId: shot.shotId,
                outcome: ShotOutcome.notRunning,
              ),
            );
          } else {
            _dispatch(match.onShot(player.id, shot, _now()));
          }
        case LeaveMessage():
          _remove(player);
          return;
        case _:
          // Acks, and messages only a host may send.
          break;
      }
    }
  }

  void _tick() {
    final now = _now();
    for (final c in _waiting.toList()) {
      if (now - c.openedAt >= joinTimeoutMs) {
        _waiting.remove(c);
        unawaited(c.channel.close());
      }
    }
    for (final p in _players.values.toList()) {
      if (p.connection == null) {
        if (now - p.droppedAt! >= graceMs || p.session.overflowing) _remove(p);
      } else if (now - p.lastHeard >= silenceMs || p.session.overflowing) {
        _dropped(p);
      } else {
        for (final frame in p.session.resend()) {
          _transmit(p, frame);
        }
      }
    }
    _dispatch(_match?.tick(now) ?? const []);
  }

  void _dropped(_Player player) {
    if (_stopped || player.connection == null) return;
    unawaited(player.connection!.channel.close());
    player
      ..connection = null
      ..droppedAt = _now();
    _match?.setConnected(player.id, connected: false);
    _sendRoster();
  }

  void _remove(_Player player) {
    if (_players.remove(player.id) == null) return;
    unawaited(player.connection?.channel.close());
    player.connection = null;
    _sendRoster();
    _dispatch(_match?.removePlayer(player.id) ?? const []);
  }

  void _dispatch(List<Outgoing> outgoing) {
    for (final (:to, :message) in outgoing) {
      if (to == null) {
        _broadcast(message);
      } else if (_players[to] case final player?) {
        _send(player, message);
      }
    }
    if (_match?.ended ?? false) {
      _match = null;
      for (final p in _players.values) {
        p
          ..signatures.clear()
          ..ready = false;
      }
      _sendRoster();
    }
  }

  void _sendRoster() => _broadcast(RosterMessage(players));

  void _broadcast(LinkMessage message) {
    for (final p in _players.values) {
      _send(p, message);
    }
  }

  void _send(_Player player, LinkMessage message) =>
      _transmit(player, player.session.wrap(message));

  void _transmit(_Player player, Frame frame) {
    final connection = player.connection;
    if (connection == null) return;
    connection.channel.send(connection.toClient!.seal(frame));
  }
}

class _Connection {
  new(
    this.channel, {
    required this.isLocal,
    required this.nonce,
    required this.openedAt,
  });

  final LinkChannel channel;
  final bool isLocal;
  final String nonce;
  final int openedAt;
  FrameCodec? fromClient;
  FrameCodec? toClient;
  _Player? player;
}

class _Player {
  new({
    required this.id,
    required this.clientId,
    required this.name,
    required this.isHost,
    required this.session,
  });

  final String id;
  final String clientId;
  final String name;
  final bool isHost;
  final ReliableSession session;

  /// In memory only, cleared when the match ends.
  final signatures = <LightMode, PlayerSignatureMessage>{};
  Team? team;
  bool ready = false;
  _Connection? connection;
  int lastHeard = 0;
  int? droppedAt;

  PlayerInfo get info => PlayerInfo(
    id: id,
    name: name,
    isHost: isHost,
    ready: ready,
    connected: connection != null,
    lights: signatures.keys.toSet(),
    team: team,
  );
}
