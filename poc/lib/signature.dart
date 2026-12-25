import 'dart:math';
import 'dart:typed_data';

import 'body_map.dart';

/// Colour and texture of the clothes, per body region. Lives in memory only.
class Signature {
  const Signature(this.regions, this.weights);

  /// Reads the pixels of the body under the crosshair. [rgb] is the same crop
  /// the model saw, [size] pixels wide.
  factory Signature.read(Uint8List rgb, int size, BodyMap map) {
    final cells = map.targetCells();
    final bins = <Region, Float64List>{};
    final weights = <Region, double>{};
    // The map's first and last cells sit on the crop's edges.
    final scale = (map.grid - 1) / (size - 1);
    double luma(int i) => 0.3 * rgb[i] + 0.59 * rgb[i + 1] + 0.11 * rgb[i + 2];
    for (var y = 0; y < size - 2; y += 2) {
      final row = (y * scale).round() * map.grid;
      for (var x = 0; x < size - 2; x += 2) {
        final cell = row + (x * scale).round();
        if (!cells.contains(cell)) continue;
        final region = map.regions[cell];
        final h = bins.putIfAbsent(region, () => Float64List(_bins));
        final i = (y * size + x) * 3;
        _addColour(h, rgb[i], rgb[i + 1], rgb[i + 2]);
        final here = luma(i);
        final change = max(
          (here - luma(i + 6)).abs(),
          (here - luma(i + size * 6)).abs(),
        );
        // Texture counts a third of colour.
        h[_colourBins +
                (change < 4
                    ? 0
                    : change < 12
                    ? 1
                    : change < 30
                    ? 2
                    : 3)] +=
            0.33;
        weights[region] = (weights[region] ?? 0) + 1;
      }
    }
    for (final h in bins.values) {
      final sum = h.fold(0.0, (a, b) => a + b);
      for (var i = 0; i < h.length; i++) {
        h[i] /= sum;
      }
    }
    weights.removeWhere((_, w) => w < minPixels);
    bins.removeWhere((r, _) => !weights.containsKey(r));
    return Signature(bins, weights);
  }

  static const minPixels = 60;
  static const _hues = 12;
  static const _greys = 6;
  static const _colourBins = _hues * 2 + _greys;
  static const _bins = _colourBins + 4;

  final Map<Region, Float64List> regions;
  final Map<Region, double> weights;

  bool get isEmpty => regions.isEmpty;

  /// Splits a pixel between neighbouring bins, so a small change of light
  /// doesn't move it to a different colour.
  static void _addColour(Float64List h, int r, int g, int b) {
    final high = max(r, max(g, b));
    final low = min(r, min(g, b));
    final chroma = high - low;
    final saturation = high == 0 ? 0.0 : chroma / high;
    // Dark or pale pixels have no reliable hue.
    final colourful =
        ((saturation - 0.15) / 0.2).clamp(0.0, 1.0) *
        ((high - 30) / 40).clamp(0.0, 1.0);
    if (colourful > 0) {
      final hue = switch (high) {
        _ when high == r => ((g - b) / chroma) % 6,
        _ when high == g => (b - r) / chroma + 2,
        _ => (r - g) / chroma + 4,
      };
      final at = hue / 6 * _hues;
      final first = at.floor();
      final rest = at - first;
      final offset = high > 140 ? _hues : 0;
      h[offset + first % _hues] += colourful * (1 - rest);
      h[offset + (first + 1) % _hues] += colourful * rest;
    }
    if (colourful < 1) {
      final at = high / 255 * (_greys - 1);
      final first = min(at.floor(), _greys - 2);
      final rest = at - first;
      h[_hues * 2 + first] += (1 - colourful) * (1 - rest);
      h[_hues * 2 + first + 1] += (1 - colourful) * rest;
    }
  }

  /// 0 (nothing alike) to 1 (the same), over the regions visible in the shot.
  /// Each region takes the best of the player's captured [views].
  double likeness(List<Signature> views) {
    var sum = 0.0;
    var total = 0.0;
    for (final MapEntry(key: region, value: mine) in regions.entries) {
      final weight = weights[region]!;
      total += weight;
      var best = 0.0;
      for (final view in views) {
        final other = view.regions[region];
        if (other == null) continue;
        var overlap = 0.0;
        for (var i = 0; i < mine.length; i++) {
          overlap += sqrt(mine[i] * other[i]);
        }
        best = max(best, overlap);
      }
      sum += weight * best;
    }
    return total == 0 ? 0 : sum / total;
  }
}

/// Who it is, or nobody when unsure. The scores are kept so the limits can be
/// tuned later from the exported numbers.
class Identity {
  const Identity({this.player, this.closest, this.best = 0, this.second = 0});

  factory Identity.of(Signature shot, Map<int, List<Signature>> players) {
    if (shot.isEmpty || players.isEmpty) return const Identity();
    final ranked = [
      for (final MapEntry(:key, :value) in players.entries)
        (player: key, score: shot.likeness(value)),
    ]..sort((a, b) => b.score.compareTo(a.score));
    final best = ranked.first;
    final second = ranked.length > 1 ? ranked[1].score : 0.0;
    return Identity(
      player: best.score >= minScore && best.score - second >= minLead
          ? best.player
          : null,
      closest: best.player,
      best: best.score,
      second: second,
    );
  }

  /// First guesses. The PoC data sets the real values.
  static const minScore = 0.75;
  static const minLead = 0.06;

  final int? player;
  final int? closest;
  final double best;
  final double second;
}
