import 'dart:math';
import 'dart:typed_data';

/// One camera frame in memory. It is never written to storage.
class Frame {
  const Frame({
    required this.width,
    required this.height,
    required this.planes,
    required this.rowStrides,
    required this.pixelStrides,
    required this.bgra,
    required this.quarterTurns,
  });

  /// Size as the sensor delivers it, before turning.
  final int width;
  final int height;

  /// One BGRA plane (iPhone) or Y, U and V planes (Android).
  final List<Uint8List> planes;
  final List<int> rowStrides;
  final List<int> pixelStrides;
  final bool bgra;

  /// Clockwise turns that make the image upright.
  final int quarterTurns;

  int get uprightWidth => quarterTurns.isOdd ? height : width;
  int get uprightHeight => quarterTurns.isOdd ? width : height;

  /// The RGB colour at upright position [x], [y], as 0xRRGGBB. Positions
  /// outside the frame take the nearest edge.
  int rgbAt(int x, int y) {
    final ux = x.clamp(0, uprightWidth - 1);
    final uy = y.clamp(0, uprightHeight - 1);
    final (sx, sy) = switch (quarterTurns % 4) {
      0 => (ux, uy),
      1 => (uy, height - 1 - ux),
      2 => (width - 1 - ux, height - 1 - uy),
      _ => (width - 1 - uy, ux),
    };
    if (bgra) {
      final i = sy * rowStrides[0] + sx * 4;
      final p = planes[0];
      return p[i + 2] << 16 | p[i + 1] << 8 | p[i];
    }
    final luma = planes[0][sy * rowStrides[0] + sx * pixelStrides[0]];
    final u =
        planes[1][(sy >> 1) * rowStrides[1] + (sx >> 1) * pixelStrides[1]] -
        128;
    final v =
        planes[2][(sy >> 1) * rowStrides[2] + (sx >> 1) * pixelStrides[2]] -
        128;
    int channel(double value) => value.round().clamp(0, 255);
    return channel(luma + 1.402 * v) << 16 |
        channel(luma - 0.344 * u - 0.714 * v) << 8 |
        channel(luma + 1.772 * u);
  }

  /// A square around the crosshair (the frame's centre), resized to [size]
  /// pixels: RGB bytes. [share] is the square's side as a share of the
  /// upright width.
  Uint8List crop({required double share, required int size}) {
    final side = uprightWidth * share;
    final left = (uprightWidth - side) / 2;
    final top = (uprightHeight - side) / 2;
    final step = side / size;
    // Shrinking a lot by picking single pixels makes noise, so average 2x2.
    final spread = max(1, (step / 2).round());
    final out = Uint8List(size * size * 3);
    var o = 0;
    for (var y = 0; y < size; y++) {
      final fy = (top + (y + 0.25) * step).floor();
      for (var x = 0; x < size; x++) {
        final fx = (left + (x + 0.25) * step).floor();
        var r = 0;
        var g = 0;
        var b = 0;
        for (var k = 0; k < 4; k++) {
          final c = rgbAt(fx + (k & 1) * spread, fy + (k >> 1) * spread);
          r += c >> 16;
          g += c >> 8 & 255;
          b += c & 255;
        }
        out[o++] = r >> 2;
        out[o++] = g >> 2;
        out[o++] = b >> 2;
      }
    }
    return out;
  }
}
