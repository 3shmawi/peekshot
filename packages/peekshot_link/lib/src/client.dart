import 'dart:async';
import 'dart:math';

import 'package:peekshot_link/src/errors.dart';
import 'package:peekshot_link/src/frame.dart';
import 'package:peekshot_link/src/messages.dart';
import 'package:peekshot_link/src/random_id.dart';
import 'package:peekshot_link/src/reliable.dart';
import 'package:peekshot_link/src/stats.dart';
import 'package:peekshot_link/src/transport.dart';

enum LinkState { connecting, connected, reconnecting, closed }

/// One player's side of the room. The host's own player uses it too.
///
/// Every message carries absolute values (HP, scores), so a screen can apply
/// them as they come, and a [WelcomeMessage] resets it after a reconnect.
class LinkClient {
  new({
    required this._connector,
    required this._room,
    required this._secret,
    required String name,
    NowMs? now,
    Random? random,
    this.heartbeatMs = 1000,
    this.silenceMs = 3500,
    this.reconnectWindowMs = 20000,
    this.attemptTimeoutMs = 4000,
  }) : _name = cleanPlayerName(name),
       _now = now ?? monotonicClock(),
       _random = random ?? Random.secure() {
    _session = ReliableSession(_now);
    _clientId = randomId(_random);
  }

  final LinkConnector _connector;
  final String _room;
  final String _secret;
  final String _name;
  final NowMs _now;
  final Random _random;
  final int heartbeatMs;

  /// No word from the host for this long counts as a drop.
  final int silenceMs;
  final int reconnectWindowMs;
  final int attemptTimeoutMs;

  late final ReliableSession _session;
  late final String _clientId;
  final stats = LinkStats();
  final _messages = StreamController<LinkMessage>.broadcast();
  final _states = StreamController<LinkState>.broadcast();

  LinkState _state = LinkState.connecting;
  LinkFailure? _failure;
  String? _playerId;
  LinkChannel? _channel;
  FrameCodec? _toHost;
  Timer? _ticker;
  int _lastHeard = 0;
  int _lastPing = 0;
  int _lastShotId = 0;

  /// Everything from the host, each reliable message once and in order.
  Stream<LinkMessage> get messages => _messages.stream;
  Stream<LinkState> get states => _states.stream;
  LinkState get state => _state;

  /// Why the link is closed; null while it isn't.
  LinkFailure? get failure => _failure;

  /// This player's id in the room, known once connected.
  String? get playerId => _playerId;

  /// The host's clock, right now.
  int get hostNow => toHostTime(_now());

  /// This phone's monotonic clock, to stamp a trigger press.
  int get localNow => _now();

  int toHostTime(int localTime) => localTime + (stats.clockOffset ?? 0);

  /// Joins the room. Throws [LinkException].
  Future<void> connect() async {
    LinkFailure? last;
    for (var attempt = 0; attempt < 3 && !_isClosed; attempt++) {
      try {
        await _attempt();
        _setState(LinkState.connected);
        return;
      } on LinkException catch (e) {
        last = e.failure;
        // Only silence is worth another try: a refusal stays a refusal.
        if (last != LinkFailure.unreachable) break;
      }
    }
    final failure = _failure ?? last ?? LinkFailure.unreachable;
    _close(failure);
    throw LinkException(failure);
  }

  void setReady({required bool ready}) => _send(ReadyMessage(ready: ready));

  void uploadSignature(SignatureUploadMessage signature) => _send(signature);

  /// Reports a trigger press at [firedAt] ([localNow] at that moment).
  /// Without a sure target, leave [targetId] and [part] out: it's a miss.
  /// Returns the id its [ShotResultMessage] will carry.
  int shoot({required int firedAt, String? targetId, BodyPart? part}) {
    final shotId = ++_lastShotId;
    final sure = targetId != null && part != null;
    _send(
      ShotMessage(
        shotId: shotId,
        firedAt: max(0, toHostTime(firedAt)),
        targetId: sure ? targetId : null,
        part: sure ? part : null,
      ),
    );
    return shotId;
  }

  Future<void> leave() async {
    if (_isClosed) return;
    _send(const LeaveMessage());
    _close(LinkFailure.left);
  }

  bool get _isClosed => _state == LinkState.closed;

  void _setState(LinkState state) {
    if (_state == state || _isClosed) return;
    _state = state;
    _states.add(state);
  }

  void _close(LinkFailure failure) {
    if (_isClosed) return;
    _failure = failure;
    _setState(LinkState.closed);
    _ticker?.cancel();
    final channel = _channel;
    _channel = null;
    unawaited(channel?.close());
    unawaited(_messages.close());
    unawaited(_states.close());
  }

  void _send(LinkMessage message) {
    if (_isClosed) return;
    // Wrapped even while offline: reliable messages go out on reconnect.
    _transmit(_session.wrap(message));
  }

  void _transmit(Frame frame) {
    final codec = _toHost;
    if (codec != null) _channel?.send(codec.seal(frame));
  }

  /// One connection: hello → join → welcome.
  Future<void> _attempt() async {
    final LinkChannel channel;
    try {
      channel = await _connector().timeout(
        Duration(milliseconds: attemptTimeoutMs),
      );
    } on Exception {
      throw const LinkException(LinkFailure.unreachable);
    }
    if (_isClosed) {
      unawaited(channel.close());
      throw LinkException(_failure ?? LinkFailure.left);
    }
    final joined = Completer<void>();
    FrameCodec? toHost;
    FrameCodec? fromHost;

    void refuse(LinkFailure failure) {
      if (!joined.isCompleted) joined.completeError(LinkException(failure));
    }

    void onText(String text) {
      if (fromHost == null) {
        final Frame hello;
        try {
          hello = FrameCodec.decodeOpen(text);
        } on LinkFormatException {
          return;
        }
        switch (hello.message) {
          case HelloMessage(:final version, :final nonce):
            if (version != linkProtocolVersion) {
              return refuse(LinkFailure.versionMismatch);
            }
            final mine = randomId(_random);
            FrameCodec codec({required bool toHost}) => FrameCodec.derive(
              secret: _secret,
              hostNonce: nonce,
              clientNonce: mine,
              toHost: toHost,
            );
            toHost = codec(toHost: true);
            fromHost = codec(toHost: false);
            channel.send(
              toHost!.seal(
                Frame(
                  JoinMessage(
                    version: linkProtocolVersion,
                    room: _room,
                    nonce: mine,
                    clientId: _clientId,
                    name: _name,
                    resume: _playerId != null,
                    received: _session.received,
                  ),
                ),
              ),
            );
          case _:
            return;
        }
        return;
      }
      final Frame frame;
      try {
        frame = fromHost!.open(text);
      } on LinkFormatException {
        // A host that doesn't trust us can only refuse in the open.
        if (!joined.isCompleted) _readRefusal(text, refuse);
        return;
      }
      if (joined.isCompleted) {
        if (identical(channel, _channel)) _onFrame(frame);
        return;
      }
      switch (frame.message) {
        case final WelcomeMessage welcome:
          _playerId = welcome.playerId;
          _channel = channel;
          _toHost = toHost;
          _lastHeard = _now();
          _session.confirm(welcome.received);
          joined.complete();
          _deliver(welcome);
          _session.resend(all: true).forEach(_transmit);
          _ping();
          _ticker ??= Timer.periodic(
            const Duration(milliseconds: 100),
            (_) => _tick(),
          );
        case RejectMessage(:final reason):
          refuse(reason);
        case _:
          break;
      }
    }

    channel.incoming.listen(
      onText,
      onError: (Object _) {},
      onDone: () {
        refuse(LinkFailure.unreachable);
        if (identical(channel, _channel)) unawaited(_reconnect());
      },
    );
    try {
      await joined.future.timeout(
        Duration(milliseconds: attemptTimeoutMs),
        onTimeout: () => throw const LinkException(LinkFailure.unreachable),
      );
    } on LinkException {
      unawaited(channel.close());
      rethrow;
    }
  }

  static void _readRefusal(String text, void Function(LinkFailure) refuse) {
    try {
      if (FrameCodec.decodeOpen(text).message case RejectMessage(
        :final reason,
      )) {
        refuse(reason);
      }
    } on LinkFormatException {
      return;
    }
  }

  void _onFrame(Frame frame) {
    _lastHeard = _now();
    final ready = _session.receive(frame);
    if (frame.seq != null) _send(const AckMessage());
    for (final message in ready) {
      switch (message) {
        case PongMessage(:final sentAt, :final hostTime):
          stats.add(sentAt: sentAt, hostTime: hostTime, now: _now());
        case AckMessage():
          break;
        case LeaveMessage():
          _close(LinkFailure.hostLeft);
          return;
        case _:
          _deliver(message);
      }
      if (_isClosed) return;
    }
  }

  void _deliver(LinkMessage message) {
    if (!_messages.isClosed) _messages.add(message);
  }

  void _ping() {
    _lastPing = _now();
    _send(PingMessage(_lastPing));
  }

  void _tick() {
    if (_state == LinkState.reconnecting || _isClosed) return;
    final now = _now();
    if (now - _lastHeard >= silenceMs) {
      unawaited(_reconnect());
      return;
    }
    // Quick pings at first, so the clock is right before the match starts.
    final interval = stats.samples < 5 ? 100 : heartbeatMs;
    if (now - _lastPing >= interval) _ping();
    _session.resend().forEach(_transmit);
  }

  Future<void> _reconnect() async {
    if (_state == LinkState.reconnecting || _isClosed) return;
    final old = _channel;
    _channel = null;
    _toHost = null;
    unawaited(old?.close());
    _setState(LinkState.reconnecting);
    final deadline = _now() + reconnectWindowMs;
    var pause = 250;
    while (!_isClosed && _now() < deadline) {
      try {
        await _attempt();
        _setState(LinkState.connected);
        return;
      } on LinkException catch (e) {
        if (e.failure != LinkFailure.unreachable) return _close(e.failure);
      }
      await Future<void>.delayed(Duration(milliseconds: pause));
      pause = min(pause * 2, 2000);
    }
    _close(LinkFailure.hostLost);
  }
}
