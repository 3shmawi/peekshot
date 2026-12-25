/// Why a phone can't be in the room, or no longer is.
enum LinkFailure {
  /// Nothing answered at any address in the invite: another network, a WiFi
  /// that keeps phones apart, or the local-network permission is off.
  unreachable,
  versionMismatch,
  badInvite,
  roomFull,
  matchInProgress,

  /// The host had already given this player's place up.
  sessionExpired,

  /// The host closed the room.
  hostLeft,

  /// The host stopped answering and reconnecting didn't work.
  hostLost,

  /// The player left.
  left,
}

class LinkException implements Exception {
  const new(this.failure);

  final LinkFailure failure;

  @override
  String toString() => 'LinkException(${failure.name})';
}

/// A message that isn't valid Peekshot protocol. Never holds its content:
/// it may end up in a log.
class LinkFormatException implements Exception {
  const new(this.what);

  final String what;

  @override
  String toString() => 'LinkFormatException($what)';
}
