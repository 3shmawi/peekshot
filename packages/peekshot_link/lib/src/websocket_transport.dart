import 'dart:async';
import 'dart:io';

import 'package:peekshot_link/src/errors.dart';
import 'package:peekshot_link/src/frame.dart';
import 'package:peekshot_link/src/invite.dart';
import 'package:peekshot_link/src/transport.dart';

const _path = '/link';

/// The host's server, on every network interface (WiFi and hotspot).
class WebSocketLinkServer implements LinkServer {
  new _(this._http) {
    _http.listen(_onRequest, onError: (Object _) {});
  }

  /// Port 0 lets the system pick a free one; [port] says which.
  static Future<WebSocketLinkServer> bind({
    InternetAddress? address,
    int port = 0,
  }) async => WebSocketLinkServer._(
    await HttpServer.bind(address ?? InternetAddress.anyIPv4, port),
  );

  final HttpServer _http;
  final _connections = StreamController<LinkChannel>();

  int get port => _http.port;

  @override
  Stream<LinkChannel> get connections => _connections.stream;

  Future<void> _onRequest(HttpRequest request) async {
    // Browsers send an Origin: a web page must not reach the game.
    if (request.uri.path != _path ||
        request.headers.value('origin') != null ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    try {
      final socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
        maxPayloadLength: maxFrameLength,
      );
      if (_connections.isClosed) {
        await socket.close();
      } else {
        _connections.add(_WebSocketChannel(socket));
      }
    } on Exception {
      return; // The phone gave up during the handshake.
    }
  }

  @override
  Future<void> close() async {
    unawaited(_connections.close());
    await _http.close();
  }
}

/// Tries every address in the invite at the same time and keeps the first
/// that answers.
LinkConnector webSocketConnector(RoomInvite invite) => () {
  final winner = Completer<LinkChannel>();
  var waiting = invite.addresses.length;
  void failed() {
    if (--waiting == 0 && !winner.isCompleted) {
      winner.completeError(const LinkException(LinkFailure.unreachable));
    }
  }

  Future<void> attempt(String ip) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      // Never through a proxy: the host is on this network.
      ..findProxy = (_) => 'DIRECT';
    try {
      final socket = await WebSocket.connect(
        'ws://$ip:${invite.port}$_path',
        compression: CompressionOptions.compressionOff,
        customClient: client,
        maxPayloadLength: maxFrameLength,
      );
      if (winner.isCompleted) {
        await socket.close();
      } else {
        winner.complete(_WebSocketChannel(socket));
      }
    } on Exception {
      failed();
    } finally {
      client.close();
    }
  }

  for (final ip in invite.addresses) {
    unawaited(attempt(ip));
  }
  if (waiting == 0) {
    winner.completeError(const LinkException(LinkFailure.unreachable));
  }
  return winner.future;
};

class _WebSocketChannel implements LinkChannel {
  new(this._socket);

  final WebSocket _socket;

  // Binary messages aren't part of the protocol.
  @override
  late final Stream<String> incoming = _socket
      .where((data) => data is String)
      .cast<String>();

  @override
  void send(String text) {
    if (_socket.readyState == WebSocket.open) _socket.add(text);
  }

  @override
  Future<void> close() async {
    try {
      await _socket.close();
    } on Exception {
      return; // Already gone.
    }
  }
}
