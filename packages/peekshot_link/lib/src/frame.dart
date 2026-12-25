import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:peekshot_link/src/errors.dart';
import 'package:peekshot_link/src/json_reader.dart';
import 'package:peekshot_link/src/messages.dart';

/// Larger messages are dropped before they are parsed.
const int maxFrameLength = 64 * 1024;

/// A message with its delivery numbers.
class Frame {
  const new(this.message, {this.seq, this.ack = 0});

  final LinkMessage message;

  /// Position among the sender's reliable messages; null for the others.
  final int? seq;

  /// The sender has received every reliable message up to this one.
  final int ack;
}

/// Signs and checks frames for one direction of one connection, so a stranger
/// on the same WiFi can't join, forge or replay. It does not hide them.
class FrameCodec {
  new _(this._mac);

  /// The key depends on both sides' random numbers: a recorded message is
  /// worthless on any other connection.
  factory derive({
    required String secret,
    required String hostNonce,
    required String clientNonce,
    required bool toHost,
  }) {
    final key = Hmac(sha256, utf8.encode(secret)).convert(
      utf8.encode(
        jsonEncode([if (toHost) 'c2h' else 'h2c', hostNonce, clientNonce]),
      ),
    );
    return FrameCodec._(Hmac(sha256, key.bytes));
  }

  static const _tagLength = 24;

  final Hmac _mac;

  String _tag(String payload) => base64Url
      .encode(_mac.convert(utf8.encode(payload)).bytes)
      .substring(0, _tagLength);

  String seal(Frame frame) {
    final payload = encodeOpen(frame);
    return '${_tag(payload)}$payload';
  }

  /// Throws [LinkFormatException] when the signature or the content is wrong.
  Frame open(String text) {
    if (text.length <= _tagLength || text.length > maxFrameLength) {
      throw const LinkFormatException('length');
    }
    final payload = text.substring(_tagLength);
    final expected = _tag(payload);
    var difference = 0;
    for (var i = 0; i < _tagLength; i++) {
      difference |= expected.codeUnitAt(i) ^ text.codeUnitAt(i);
    }
    if (difference != 0) throw const LinkFormatException('signature');
    return decodeOpen(payload);
  }

  /// The signed text without its signature. Only to read the client's nonce,
  /// which is needed to check that same signature.
  static String unverifiedPayload(String text) {
    if (text.length <= _tagLength || text.length > maxFrameLength) {
      throw const LinkFormatException('length');
    }
    return text.substring(_tagLength);
  }

  static String encodeOpen(Frame frame) => jsonEncode({
    's': ?frame.seq,
    'a': frame.ack,
    't': frame.message.type,
    'd': frame.message.toJson(),
  });

  static Frame decodeOpen(String text) {
    if (text.length > maxFrameLength) throw const LinkFormatException('length');
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const LinkFormatException('json');
    }
    final d = JsonReader.of(json, 'frame');
    final message = LinkMessage.fromJson(d.string('t'), d.object('d'));
    final seq = d.integerOrNull('s', min: 1);
    if (message.reliable != (seq != null)) {
      throw const LinkFormatException('s');
    }
    return Frame(message, seq: seq, ack: d.integer('a'));
  }
}
