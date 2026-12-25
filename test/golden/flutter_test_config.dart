import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Golden tests in this folder accept a tiny pixel difference. The baselines
/// are generated on Linux, as in CI (anti-aliasing differs a little between
/// platforms). Text uses Flutter's test font (boxes): the goldens check
/// layout, colours, direction and theme — not glyph shapes.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final base = goldenFileComparator;
  if (base is LocalFileComparator) {
    goldenFileComparator = TolerantGoldenComparator(
      base.basedir.resolve('golden_test.dart'),
    );
  }
  await testMain();
}

class TolerantGoldenComparator extends LocalFileComparator {
  new(super.testFile, {this.tolerance = 0.005});

  /// Largest share of differing pixels still accepted (0.5 %).
  final double tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed || result.diffPercent <= tolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}
