import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:peekshot_link/peekshot_link.dart';
import 'package:peekshot_link/src/frame.dart';
import 'package:peekshot_link/src/reliable.dart';
import 'package:test/test.dart';

const _score = ScoreMessage(
  players: [PlayerScore(playerId: 'p1', kills: 1, deaths: 2, team: Team.b)],
  teamA: 3,
  teamB: 4,
);
const _start = MatchStartMessage(
  config: MatchConfig(mode: GameMode.teamDeathmatch, nightOps: true),
  startsAt: 1,
  endsAt: 2,
);
const _player = PlayerInfo(
  id: 'p1',
  name: 'منى',
  isHost: true,
  ready: false,
  connected: true,
  lights: {LightMode.night},
  team: Team.a,
);

final List<LinkMessage> _oneOfEach = [
  const HelloMessage(version: 1, nonce: 'n'),
  const JoinMessage(
    version: 1,
    room: 'ABCD',
    nonce: 'n',
    clientId: 'c',
    name: 'منى',
    resume: true,
    received: 9,
  ),
  const WelcomeMessage(
    playerId: 'p1',
    received: 3,
    players: [_player],
    match: MatchSnapshot(
      start: _start,
      lives: [
        LifeState(playerId: 'p1', hp: 0, protectedUntil: 0, respawnAt: 7),
        LifeState(playerId: 'p2', hp: 50, protectedUntil: 5),
      ],
      score: _score,
    ),
  ),
  const RejectMessage(LinkFailure.roomFull),
  const LeaveMessage(),
  const ReadyMessage(ready: true),
  const RosterMessage([_player]),
  SignatureUploadMessage(light: LightMode.day, bytes: Uint8List(300)),
  PlayerSignatureMessage(
    playerId: 'p1',
    light: LightMode.night,
    bytes: Uint8List(300),
  ),
  _start,
  const ShotMessage(shotId: 1, firedAt: 2),
  const ShotMessage(shotId: 1, firedAt: 2, targetId: 'p2', part: BodyPart.limb),
  const ShotResultMessage(shotId: 1, outcome: ShotOutcome.hit),
  const HitMessage(shooterId: 'p1', targetId: 'p2', part: BodyPart.head),
  const DamageMessage(playerId: 'p2', amount: 40, hp: 60),
  const DeathMessage(playerId: 'p2', killerId: 'p1', respawnAt: 5),
  const RespawnMessage(playerId: 'p2', hp: 100, protectedUntil: 9),
  _score,
  const MatchEndMessage(
    reason: EndReason.timeUp,
    score: _score,
    winnerIds: ['p1'],
    winningTeam: Team.b,
  ),
  const PingMessage(5),
  const PongMessage(sentAt: 5, hostTime: 6),
  const AckMessage(),
];

FrameCodec _codec({String secret = 's', String nonce = 'h', bool up = true}) =>
    FrameCodec.derive(
      secret: secret,
      hostNonce: nonce,
      clientNonce: 'c',
      toHost: up,
    );

Matcher get _refused => throwsA(isA<LinkFormatException>());

void main() {
  group('messages', () {
    for (final m in _oneOfEach) {
      test('${m.type} survives the trip', () {
        final frame = Frame(m, seq: m.reliable ? 4 : null, ack: 2);
        final back = _codec().open(_codec().seal(frame));
        expect(back.message.runtimeType, m.runtimeType);
        expect(jsonEncode(back.message), jsonEncode(m));
        expect((back.seq, back.ack), (frame.seq, 2));
      });
    }

    test('a shot and its hit are small', () {
      final sizes = _oneOfEach
          .where((m) => m is ShotMessage || m is HitMessage)
          .map((m) => _codec().seal(Frame(m, seq: 100)).length);
      expect(sizes.reduce(max), lessThan(160));
    });

    test('the largest signature fits in a frame', () {
      final m = PlayerSignatureMessage(
        playerId: 'p1',
        light: LightMode.day,
        bytes: Uint8List(maxSignatureBytes),
      );
      expect(_codec().seal(Frame(m, seq: 1)).length, lessThan(maxFrameLength));
    });
  });

  group('hostile input', () {
    test('another secret, connection or direction does not open a frame', () {
      final text = _codec().seal(const Frame(AckMessage()));
      expect(() => _codec(secret: 'x').open(text), _refused);
      expect(() => _codec(nonce: 'x').open(text), _refused);
      expect(() => _codec(up: false).open(text), _refused);
    });

    test('a changed character is noticed', () {
      final text = _codec().seal(
        const Frame(ShotMessage(shotId: 1, firedAt: 2), seq: 1),
      );
      for (var i = 0; i < text.length; i++) {
        final changed = text.replaceRange(i, i + 1, text[i] == 'A' ? 'B' : 'A');
        expect(() => _codec().open(changed), _refused);
      }
    });

    for (final text in [
      '',
      'x',
      '[]',
      'null',
      '{"t":"ack"}',
      '{"t":"nope","a":0,"d":{}}',
      '{"t":"ack","a":-1,"d":{}}',
      '{"t":"ack","a":1.5,"d":{}}',
      '{"t":"ack","a":0,"s":1,"d":{}}',
      '{"t":"ready","a":0,"d":{"r":true}}',
      '{"t":"ready","a":0,"s":1,"d":{"r":"true"}}',
      '{"t":"shot","a":0,"s":1,"d":{"n":0,"t":1}}',
      '{"t":"shot","a":0,"s":1,"d":{"n":1,"t":1,"i":"p1"}}',
      '{"t":"shot","a":0,"s":1,"d":{"n":1,"t":1,"i":"p1","p":"tail"}}',
      '{"t":"sigUp","a":0,"s":1,"d":{"l":"day","b":"%%%"}}',
      '{"t":"sigUp","a":0,"s":1,"d":{"l":"day","b":""}}',
      '{"t":"roster","a":0,"s":1,"d":{"p":[1]}}',
    ]) {
      test('refuses $text', () {
        expect(() => FrameCodec.decodeOpen(text), _refused);
      });
    }

    test('refuses a frame that is too long before reading it', () {
      expect(() => FrameCodec.decodeOpen('[' * (maxFrameLength + 1)), _refused);
    });

    test('names lose invisible characters and extra length', () {
      expect(cleanPlayerName('  A\u202Eb\n\u200B  '), 'Ab');
      expect(cleanPlayerName('منى أحمد'), 'منى أحمد');
      expect(cleanPlayerName('😀' * 50).runes, hasLength(maxNameLength));
      expect(cleanPlayerName('\u200F \u0000'), isEmpty);
    });
  });

  group('delivery', () {
    test('sorts, drops duplicates and resends only what is missing', () {
      var now = 0;
      final sender = ReliableSession(() => now);
      final receiver = ReliableSession(() => now);
      final frames = [
        for (var i = 1; i <= 3; i++)
          sender.wrap(ShotMessage(shotId: i, firedAt: 0)),
      ];
      List<int> ids(List<LinkMessage> m) =>
          m.cast<ShotMessage>().map((s) => s.shotId).toList();

      expect(ids(receiver.receive(frames[2])), isEmpty);
      expect(ids(receiver.receive(frames[0])), [1]);
      expect(ids(receiver.receive(frames[0])), isEmpty);
      sender.receive(receiver.wrap(const AckMessage()));
      expect(sender.resend(), isEmpty);
      now = 400;
      final again = sender.resend();
      expect(again.map((f) => f.seq), [2, 3]);
      expect(ids(receiver.receive(again.first)), [2, 3]);
      expect(receiver.received, 3);
    });

    test('ignores numbers far ahead, so memory stays small', () {
      final receiver = ReliableSession(() => 0);
      const far = Frame(ReadyMessage(ready: true), seq: 100000);
      expect(receiver.receive(far), isEmpty);
      expect(receiver.received, 0);
    });
  });
}
