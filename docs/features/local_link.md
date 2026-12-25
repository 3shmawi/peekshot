# Feature: local link (offline matches between phones)

## What it does
One phone hosts, the others join over the same WiFi or the host's hotspot. No
internet, server or account. iPhone and Android play together. The code is
`packages/peekshot_link`: plain Dart, no Flutter, so it runs in fast tests and
on a computer.

There is no screen yet. The lobby and match screens use this package later.

## User flows
1. The host opens a room. The phone starts a server and shows a QR code.
2. Guests scan it. The code holds up to three addresses, the port, a room code
   and a secret; the guest tries all addresses at once.
3. Everyone uploads a clothing signature and taps ready.
4. The host starts. Shots go to the host, which decides and tells everyone.
5. The match ends, and the host forgets every signature.

## Architecture
| File | Job |
|---|---|
| `host.dart` | `LinkHost`: the room, players, drops, broadcasts |
| `client.dart` | `LinkClient`: one player; reconnects by itself |
| `referee.dart` | `Referee`: match rules, pure logic |
| `messages.dart` | Typed messages, protocol version |
| `frame.dart` | JSON + signature on the wire |
| `reliable.dart` | Exactly once, in order, also across a reconnect |
| `stats.dart` | Round trip and clock offset |
| `invite.dart`, `address.dart` | QR content; which address to show |
| `websocket_transport.dart` | The real network (`dart:io`) |

**The host's own player is a normal client** on an in-memory connection, so
there is one code path to test.

### Messages
All times are the host's clock in ms.

| Direction | Messages |
|---|---|
| Connection | `hello`, `join`, `welcome`, `reject`, `leave`, `ping`/`pong` (heartbeat), `ack` |
| Client → host | `ready`, `sigUp`, `shot` |
| Host → one | `shotRes` (what became of your shot) |
| Host → all | `roster`, `sig`, `start`, `hit`, `damage`, `death`, `respawn`, `score`, `end` |

- **Reliable** messages have a number. The other side confirms them;
  unconfirmed ones are sent again after 300 ms, or after a reconnect.
  Duplicates are dropped and early ones wait for the gap to close.
- HP and scores are always absolute values, and `welcome` carries the whole
  match, so a phone that comes back is right at once.
- A shot message is under 160 bytes.
- Changing a message in a way old apps don't understand: raise
  `linkProtocolVersion`. Different versions refuse each other.

### What the host checks on a shot
Match running, shot not seen before, time believable (at most 2 s old), shooter
alive, cooldown over, target exists, not a teammate, connected, alive and not
protected after a respawn.

If two players fire together, both count: a shot fired before its shooter died
is accepted for 300 ms.

### Drops
| Event | Result |
|---|---|
| No word for 3.5 s, or the connection closes | "Reconnecting"; nobody can hit that player |
| Back within 20 s | Same player, same score, missed messages delivered |
| Longer | Removed; the match ends if too few players or a team is empty |
| Host closes the room | Everyone gets `hostLeft` at once |
| Host vanishes | `hostLost` after 20 s. The match can't continue: no host migration in the MVP |

## Security and privacy
- Every message is signed with a key made from the QR secret and random numbers
  of that connection. A stranger on the same WiFi can't join, forge or replay.
- **Messages are signed, not encrypted.** Someone on the same WiFi with the
  right tools could read names, scores and clothing signatures, never images.
  Encrypting them would also change the app's export-compliance answer
  (`ITSAppUsesNonExemptEncryption`).
- Players in the room trust each other: a player with a modified app could
  cheat. The host stops impossible shots, not lies about who was in view.
- A QR code with an internet address is refused.
- Web pages can't connect; messages over 64 KB are refused.
- Never log an invite, a name or a signature. `RoomInvite.toString()` and
  `LinkStats.toString()` are safe to log.

## Platform setup
- **iOS:** `NSLocalNetworkUsageDescription` is set, English and Arabic in one
  text. iOS shows the prompt on the first connection. If the player refused,
  joining fails as `unreachable`, so the lobby must mention Settings.
- **Android:** the release manifest now asks for `INTERNET`; Flutter adds it
  only to debug and profile builds.
- **Android cleartext rule:** nothing to change. It applies to Android's own
  HTTP classes, not to Dart sockets, so cleartext stays forbidden for the rest.
- **Android 17:** when the app targets SDK 37 (Flutter 3.47.8 targets 36), it
  must ask for
  [`ACCESS_LOCAL_NETWORK`](https://developer.android.com/privacy-and-security/local-network-permission)
  at runtime. Google says not to ask earlier.
- **Host address:** hotspot first (`bridge100` or 172.20.10.1 on iPhone;
  `ap0`, `swlan0`, `wlan1` on Android), then WiFi. Mobile data and VPN are
  left out.

## Round trip
| Where | p50 | p95 | Max |
|---|---|---|---|
| Both ends on one cloud computer, 2026-12-25 | 1 ms | 3 ms | 7 ms |
| Real WiFi router | not measured yet | | |
| iPhone hotspot | not measured yet | | |
| Android hotspot | not measured yet | | |

The first row only shows that the engine itself adds almost nothing.

Measure a real network with two computers, or a computer and a phone running
the app:
```bash
cd packages/peekshot_link && dart run bin/rtt.dart host
```
```bash
cd packages/peekshot_link && dart run bin/rtt.dart join '<invite>' 60
```
In the app, log `client.stats` at the end of a match.

## Tests
`packages/peekshot_link/test`, run by CI:
- 4, 6 and 8 players with 15 % loss, duplicates, reordering and dropped
  connections: every phone ends with the same HP, kills and hit order.
- Joining, lobby, clock, drops, host leaving, match rules, broken and forged
  messages, QR content, and real WebSockets on one machine.

**Not tested: anything on real phones.** To check in the PoC:
1. iPhone ↔ Android on a router, and each as hotspot host.
2. An Android guest on a hotspot **without internet**: Android may keep using
   mobile data for the app. If joining fails there, the app has to bind itself
   to the WiFi network with native code.
3. The interface names above on several phones.
4. The iOS prompt, allowed and refused.
5. A phone call or a locked screen during a match.

## Decisions & edge cases
- WebSocket over TCP: one lost packet delays the next ones, but works the same
  on both systems without native code. If real WiFi shows long p95 times, UDP
  can replace the transport without touching the rest.
- No Nearby Connections or MultipeerConnectivity: they don't connect iPhone
  with Android.

## Demo & post
No demo: nothing to see yet. It comes with `local_lobby`.
