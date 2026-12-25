import 'dart:async';
import 'dart:math';

import 'package:peekshot_link/src/errors.dart';
import 'package:peekshot_link/src/transport.dart';

/// A pretend network between one host and its guests. Change its settings
/// during a test to make it worse or better.
class FaultyNetwork implements LinkServer {
  new({int seed = 1}) : _random = Random(seed);

  final Random _random;
  final _connections = StreamController<LinkChannel>();
  final _open = <_FaultyChannel>{};

  /// Share of messages that never arrive, or arrive twice (0 to 1).
  double loss = 0;
  double duplication = 0;

  /// One-way delay. A random part of [jitterMs] is added to each message, so
  /// later ones can overtake earlier ones.
  int delayMs = 5;
  int jitterMs = 0;

  /// No new connections while true.
  bool down = false;

  @override
  Stream<LinkChannel> get connections => _connections.stream;

  Future<LinkChannel> connect() async {
    await Future<void>.delayed(Duration(milliseconds: delayMs));
    if (down || _connections.isClosed) {
      throw const LinkException(LinkFailure.unreachable);
    }
    final host = _FaultyChannel(this);
    final guest = _FaultyChannel(this)..other = host;
    host.other = guest;
    _open.addAll([host, guest]);
    _connections.add(host);
    return guest;
  }

  /// Everyone's connection breaks at once, with a clean close.
  Future<void> cutAll() async {
    for (final channel in _open.toList()) {
      await channel.close();
    }
  }

  void _carry(_FaultyChannel to, String text) {
    if (_random.nextDouble() < loss) return;
    final copies = _random.nextDouble() < duplication ? 2 : 1;
    for (var i = 0; i < copies; i++) {
      final jitter = jitterMs == 0 ? 0 : _random.nextInt(jitterMs);
      Timer(Duration(milliseconds: delayMs + jitter), () {
        if (!to._in.isClosed) to._in.add(text);
      });
    }
  }

  @override
  Future<void> close() async {
    await cutAll();
    unawaited(_connections.close());
  }
}

class _FaultyChannel implements LinkChannel {
  new(this._network);

  final FaultyNetwork _network;
  late final _FaultyChannel other;
  final _in = StreamController<String>();

  @override
  Stream<String> get incoming => _in.stream;

  @override
  void send(String text) {
    if (!_in.isClosed) _network._carry(other, text);
  }

  @override
  Future<void> close() async {
    _network._open.removeAll([this, other]);
    unawaited(_in.close());
    // What is already on its way still arrives before the other end closes.
    Timer(Duration(milliseconds: _network.delayMs + _network.jitterMs), () {
      unawaited(other._in.close());
    });
  }
}
