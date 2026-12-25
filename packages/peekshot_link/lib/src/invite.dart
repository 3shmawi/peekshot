import 'dart:math';

import 'package:meta/meta.dart';
import 'package:peekshot_link/src/address.dart';
import 'package:peekshot_link/src/errors.dart';
import 'package:peekshot_link/src/random_id.dart';

/// What the host's QR code holds. Treat it like a password: whoever has it
/// can join. Never log it.
@immutable
class RoomInvite {
  const new({
    required this.addresses,
    required this.port,
    required this.room,
    required this.secret,
  });

  factory create({
    required List<String> addresses,
    required int port,
    Random? random,
  }) {
    final source = random ?? Random.secure();
    return RoomInvite(
      addresses: addresses.take(maxAddresses).toList(),
      port: port,
      room: [
        for (var i = 0; i < 4; i++) _letters[source.nextInt(_letters.length)],
      ].join(),
      secret: randomId(source),
    );
  }

  /// Reads a scanned code. Only local addresses are accepted, so a stranger's
  /// code can't make the phone contact a server on the internet.
  /// Throws [LinkFormatException].
  factory parse(String text) {
    if (text.length > 200) throw const LinkFormatException('invite');
    final parts = text.trim().split('|');
    if (parts.length != 5 || parts.first != _prefix) {
      throw const LinkFormatException('invite');
    }
    final addresses = parts[1].split(',');
    final port = int.tryParse(parts[2]) ?? 0;
    if (addresses.length > maxAddresses || !addresses.every(isPrivateIPv4)) {
      throw const LinkFormatException('address');
    }
    if (port < 1024 || port > 65535) throw const LinkFormatException('port');
    if (!RegExp('^[$_letters]{4}\$').hasMatch(parts[3])) {
      throw const LinkFormatException('room');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(parts[4])) {
      throw const LinkFormatException('secret');
    }
    return RoomInvite(
      addresses: addresses,
      port: port,
      room: parts[3],
      secret: parts[4],
    );
  }

  static const maxAddresses = 3;
  static const _prefix = 'PEEKSHOT1';

  /// Without letters and digits that look alike.
  static const _letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  final List<String> addresses;
  final int port;

  /// Shown on both screens, so players can see they are in the same room.
  final String room;
  final String secret;

  /// The QR code's text.
  String encode() =>
      [_prefix, addresses.join(','), '$port', room, secret].join('|');

  /// Without the secret.
  @override
  String toString() => 'RoomInvite($room)';
}
