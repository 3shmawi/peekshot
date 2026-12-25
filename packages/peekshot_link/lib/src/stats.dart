import 'dart:collection';

/// Round-trip times to the host, and the offset between both clocks.
class LinkStats {
  /// Clock offset comes from the fastest of the last few pings: the less
  /// time on the road, the smaller the possible error (half of it).
  static const _window = 10;
  static const _maxSamples = 2000;

  final _recent = Queue<({int rtt, int offset})>();
  final _rtts = Queue<int>();

  /// Milliseconds to add to this phone's clock to get the host's.
  int? get clockOffset => _recent.isEmpty
      ? null
      : _recent.reduce((a, b) => b.rtt < a.rtt ? b : a).offset;

  int? get lastRtt => _rtts.lastOrNull;
  int get samples => _rtts.length;

  void add({required int sentAt, required int hostTime, required int now}) {
    final rtt = now - sentAt;
    if (rtt < 0) return;
    _recent.add((rtt: rtt, offset: hostTime - (sentAt + rtt ~/ 2)));
    if (_recent.length > _window) _recent.removeFirst();
    _rtts.add(rtt);
    if (_rtts.length > _maxSamples) _rtts.removeFirst();
  }

  /// Round trip not exceeded by [percent] % of the pings.
  int? rttPercentile(int percent) {
    if (_rtts.isEmpty) return null;
    final sorted = _rtts.toList()..sort();
    return sorted[((sorted.length - 1) * percent / 100).ceil()];
  }

  /// One line for the log: numbers only, no names or addresses.
  @override
  String toString() =>
      'rtt ms: last $lastRtt, p50 ${rttPercentile(50)}, '
      'p95 ${rttPercentile(95)}, max ${rttPercentile(100)} ($samples pings)';
}
