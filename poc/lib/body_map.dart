import 'dart:typed_data';

enum Region { head, arm, torso, leg }

/// BodyPix's 24 parts: 0-1 face, 2-11 arms and hands, 12-13 torso, 14-23 legs
/// and feet.
Region regionOfPart(int part) => switch (part) {
  < 2 => Region.head,
  < 12 => Region.arm,
  < 14 => Region.torso,
  _ => Region.leg,
};

/// What the model saw in one crop: a coarse [grid] x [grid] map.
class BodyMap {
  BodyMap({
    required this.grid,
    required this.person,
    required Float32List parts,
  }) : regions = List.generate(grid * grid, (cell) {
         var best = 0;
         for (var p = 1; p < 24; p++) {
           if (parts[cell * 24 + p] > parts[cell * 24 + best]) best = p;
         }
         return regionOfPart(best);
       });

  static const personThreshold = 0.5;

  final int grid;

  /// Probability per cell that a person is there.
  final Float32List person;
  final List<Region> regions;

  int get _centre => (grid ~/ 2) * grid + grid ~/ 2;

  double get centreScore => person[_centre];

  /// The body part under the crosshair, or null.
  Region? get target => centreScore < personThreshold ? null : regions[_centre];

  /// Cells of the body under the crosshair: joined to the centre without a
  /// gap. Two people who overlap in the picture still count as one body.
  Set<int> targetCells() {
    if (target == null) return const {};
    final found = {_centre};
    final open = [_centre];
    while (open.isNotEmpty) {
      final cell = open.removeLast();
      final x = cell % grid;
      for (final next in [
        if (x > 0) cell - 1,
        if (x < grid - 1) cell + 1,
        cell - grid,
        cell + grid,
      ]) {
        if (next < 0 || next >= grid * grid) continue;
        if (person[next] >= personThreshold && found.add(next)) open.add(next);
      }
    }
    return found;
  }
}
