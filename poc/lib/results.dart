import 'body_map.dart';

/// What the tester really aimed at.
enum Situation { open, armOnly, empty }

/// One test shot: numbers only, no picture and no names.
class Shot {
  const Shot({
    required this.situation,
    required this.night,
    required this.metres,
    required this.model,
    required this.aimedPlayer,
    required this.aimedRegion,
    required this.foundPlayer,
    required this.foundRegion,
    required this.closest,
    required this.best,
    required this.second,
    required this.person,
    required this.share,
    required this.frameAgeMs,
    required this.cropMs,
    required this.modelMs,
    required this.signatureMs,
    required this.totalMs,
  });

  final Situation situation;
  final bool night;
  final int metres;
  final String model;
  final int? aimedPlayer;
  final Region? aimedRegion;
  final int? foundPlayer;
  final Region? foundRegion;
  final int? closest;
  final double best;
  final double second;
  final double person;
  final double share;
  final int frameAgeMs;
  final int cropMs;
  final int modelMs;
  final int signatureMs;
  final int totalMs;

  bool get rightPlayer => foundPlayer != null && foundPlayer == aimedPlayer;

  /// The one result the game must never give.
  bool get wrongPlayer => foundPlayer != null && foundPlayer != aimedPlayer;

  /// Arms and legs do the same damage, so mixing them up is fine.
  bool get rightDamage => _damage(foundRegion) == _damage(aimedRegion);

  static int _damage(Region? r) => switch (r) {
    null => 0,
    Region.head => 40,
    Region.torso => 20,
    Region.arm || Region.leg => 10,
  };

  static const header =
      'situation,light,metres,model,aimed_player,aimed_region,found_player,'
      'found_region,closest,best,second,person,crop,frame_age_ms,crop_ms,'
      'model_ms,signature_ms,total_ms';

  String toCsv() => [
    situation.name,
    if (night) 'torch' else 'day',
    metres,
    model,
    aimedPlayer ?? '',
    aimedRegion?.name ?? '',
    foundPlayer ?? '',
    foundRegion?.name ?? '',
    closest ?? '',
    best.toStringAsFixed(3),
    second.toStringAsFixed(3),
    person.toStringAsFixed(2),
    share,
    frameAgeMs,
    cropMs,
    modelMs,
    signatureMs,
    totalMs,
  ].join(',');
}

String csvOf(List<Shot> shots) =>
    [Shot.header, ...shots.map((s) => s.toCsv())].join('\n');

/// One line per kind of test.
List<String> summaryOf(List<Shot> shots) {
  final groups = <String, List<Shot>>{};
  for (final s in shots) {
    groups
        .putIfAbsent(
          '${s.situation.name} · ${s.night ? 'torch' : 'day'} · ${s.model}',
          () => [],
        )
        .add(s);
  }
  return [
    for (final MapEntry(:key, :value) in groups.entries)
      () {
        String share(bool Function(Shot) test) =>
            '${(100 * value.where(test).length / value.length).round()} %';
        final times = value.map((s) => s.totalMs).toList()..sort();
        final p95 = times[((times.length - 1) * 0.95).round()];
        final p50 = times[(times.length - 1) ~/ 2];
        final line = value.first.situation == Situation.empty
            ? 'false body ${share((s) => s.foundRegion != null)}, '
                  'false hit ${share((s) => s.wrongPlayer)}'
            : 'body found ${share((s) => s.foundRegion != null)}, '
                  'right damage ${share((s) => s.rightDamage)}, '
                  'right player ${share((s) => s.rightPlayer)}, '
                  'WRONG player ${share((s) => s.wrongPlayer)}';
        return '$key (${value.length} shots): $line, '
            'time p50 $p50 ms, p95 $p95 ms';
      }(),
  ];
}
