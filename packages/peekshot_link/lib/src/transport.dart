import 'dart:async';

/// One two-way connection that carries whole text messages.
abstract interface class LinkChannel {
  /// Single-subscription; closes when the connection is gone.
  Stream<String> get incoming;

  void send(String text);

  Future<void> close();
}

/// Accepts connections (the host's side).
abstract interface class LinkServer {
  Stream<LinkChannel> get connections;

  Future<void> close();
}

/// Opens a new connection to the host. Called again for every reconnect.
typedef LinkConnector = Future<LinkChannel> Function();

/// Two ends of a direct in-process connection. The host's own player uses it,
/// so host and guests run exactly the same client code.
(LinkChannel, LinkChannel) directChannel() {
  final aToB = StreamController<String>();
  final bToA = StreamController<String>();
  return (_DirectChannel(bToA, aToB), _DirectChannel(aToB, bToA));
}

class _DirectChannel implements LinkChannel {
  new(this._in, this._out);

  final StreamController<String> _in;
  final StreamController<String> _out;

  @override
  Stream<String> get incoming => _in.stream;

  @override
  void send(String text) {
    if (!_out.isClosed) _out.add(text);
  }

  @override
  Future<void> close() async {
    // Not awaited: `close` completes only once somebody listens.
    unawaited(_in.close());
    unawaited(_out.close());
  }
}
