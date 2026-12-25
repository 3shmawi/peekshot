import 'dart:collection';

import 'package:peekshot_link/src/frame.dart';
import 'package:peekshot_link/src/messages.dart';

/// Milliseconds on a clock that never jumps (not the wall clock).
typedef NowMs = int Function();

NowMs monotonicClock() {
  final watch = Stopwatch()..start();
  return () => watch.elapsedMilliseconds;
}

/// Delivery for one player in both directions: numbers reliable messages,
/// resends what wasn't confirmed, and drops duplicates and sorts late ones.
/// It outlives the connection, so nothing is lost in a short drop.
class ReliableSession {
  new(this._now, {this.resendAfterMs = 300});

  /// More unconfirmed messages than this means the other side is gone.
  static const maxPending = 1024;

  /// Messages this far ahead of the expected one are ignored (resent later).
  static const maxAhead = 256;

  final NowMs _now;
  final int resendAfterMs;

  final _pending = Queue<_Pending>();
  final _early = <int, LinkMessage>{};
  int _lastSent = 0;
  int _received = 0;

  /// Last reliable message received with none missing before it.
  int get received => _received;

  bool get overflowing => _pending.length > maxPending;

  /// The frame to send for [message]; reliable ones are kept until confirmed.
  Frame wrap(LinkMessage message) {
    if (!message.reliable) return Frame(message, ack: _received);
    final seq = ++_lastSent;
    _pending.add(_Pending(seq, message, _now()));
    return Frame(message, seq: seq, ack: _received);
  }

  /// What to hand to the app, in order: nothing for a duplicate or an early
  /// message, several when a gap closes.
  List<LinkMessage> receive(Frame frame) {
    confirm(frame.ack);
    final seq = frame.seq;
    if (seq == null) return [frame.message];
    if (seq <= _received || seq > _received + maxAhead) return const [];
    _early[seq] = frame.message;
    final ready = <LinkMessage>[];
    for (
      var next = _early.remove(_received + 1);
      next != null;
      next = _early.remove(_received + 1)
    ) {
      _received++;
      ready.add(next);
    }
    return ready;
  }

  void confirm(int upTo) {
    while (_pending.isNotEmpty && _pending.first.seq <= upTo) {
      _pending.removeFirst();
    }
  }

  /// Unconfirmed messages that waited long enough, or [all] of them after a
  /// reconnect.
  List<Frame> resend({bool all = false}) {
    final now = _now();
    return [
      for (final p in _pending)
        if (all || now - p.sentAt >= resendAfterMs)
          Frame((p..sentAt = now).message, seq: p.seq, ack: _received),
    ];
  }
}

class _Pending {
  new(this.seq, this.message, this.sentAt);

  final int seq;
  final LinkMessage message;
  int sentAt;
}
