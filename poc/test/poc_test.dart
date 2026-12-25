import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:poc/analyzer.dart';
import 'package:poc/body_map.dart';
import 'package:poc/frame.dart';
import 'package:poc/results.dart';
import 'package:poc/signature.dart';

/// A frame with one colour per upright pixel, stored turned like a sensor
/// would, with padding at the end of each row.
Frame bgraFrame(int w, int h, int Function(int x, int y) rgb, int turns) {
  final sw = turns.isOdd ? h : w;
  final sh = turns.isOdd ? w : h;
  final stride = sw * 4 + 8;
  final bytes = Uint8List(stride * sh);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final (sx, sy) = switch (turns) {
        0 => (x, y),
        1 => (y, w - 1 - x),
        2 => (w - 1 - x, h - 1 - y),
        _ => (h - 1 - y, x),
      };
      final i = sy * stride + sx * 4;
      final c = rgb(x, y);
      bytes[i] = c & 255;
      bytes[i + 1] = c >> 8 & 255;
      bytes[i + 2] = c >> 16;
    }
  }
  return Frame(
    width: sw,
    height: sh,
    planes: [bytes],
    rowStrides: [stride],
    pixelStrides: const [4],
    bgra: true,
    quarterTurns: turns,
  );
}

/// A map where everyone is [region], as wide as [columns] cells.
BodyMap mapOf(Region region, {int grid = 23, Set<int>? columns}) {
  final part = const {
    Region.head: 0,
    Region.arm: 5,
    Region.torso: 12,
    Region.leg: 20,
  }[region]!;
  final person = Float32List(grid * grid);
  final parts = Float32List(grid * grid * 24);
  for (var i = 0; i < grid * grid; i++) {
    person[i] = columns == null || columns.contains(i % grid) ? 0.9 : 0.1;
    parts[i * 24 + part] = 1;
  }
  return BodyMap(grid: grid, person: person, parts: parts);
}

Uint8List plain(int size, int rgb) {
  final out = Uint8List(size * size * 3);
  for (var i = 0; i < out.length; i += 3) {
    out[i] = rgb >> 16;
    out[i + 1] = rgb >> 8 & 255;
    out[i + 2] = rgb & 255;
  }
  return out;
}

void main() {
  group('frame', () {
    test('is upright whichever way the sensor is mounted', () {
      int colour(int x, int y) => (x * 20) << 16 | (y * 20) << 8 | 7;
      for (var turns = 0; turns < 4; turns++) {
        final f = bgraFrame(6, 10, colour, turns);
        expect((f.uprightWidth, f.uprightHeight), (6, 10));
        for (final (x, y) in [(0, 0), (5, 0), (0, 9), (3, 4)]) {
          expect(f.rgbAt(x, y), colour(x, y), reason: '$turns turns, $x,$y');
        }
      }
    });

    test('reads Android colours, planar and interleaved', () {
      // Pure red in YUV.
      for (final step in [1, 2]) {
        final f = Frame(
          width: 4,
          height: 4,
          planes: [
            Uint8List(16)..fillRange(0, 16, 76),
            Uint8List(8)..fillRange(0, 8, 85),
            Uint8List(8)..fillRange(0, 8, 255),
          ],
          rowStrides: [4, 2 * step, 2 * step],
          pixelStrides: [1, step, step],
          bgra: false,
          quarterTurns: 0,
        );
        final c = f.rgbAt(3, 3);
        expect(c >> 16, greaterThan(245));
        expect(c >> 8 & 255, lessThan(10));
        expect(c & 255, lessThan(10));
      }
    });

    test('the crop is centred on the crosshair', () {
      final f = bgraFrame(
        100,
        200,
        (x, y) => x >= 40 && x < 60 && y >= 90 && y < 110 ? 0xFF0000 : 0xFF,
        1,
      );
      final crop = f.crop(share: 0.4, size: 40);
      int red(int x, int y) => crop[(y * 40 + x) * 3];
      expect(red(20, 20), 255);
      expect([red(5, 20), red(35, 20), red(20, 5), red(20, 35)], [0, 0, 0, 0]);
    });
  });

  group('body map', () {
    test('no person under the crosshair is no target', () {
      final map = mapOf(Region.arm, columns: {1, 2, 3});
      expect(map.target, isNull);
      expect(map.targetCells(), isEmpty);
    });

    test('someone standing apart is not mixed in', () {
      final map = mapOf(Region.torso, columns: {10, 11, 12, 20, 21});
      expect(map.target, Region.torso);
      expect(map.targetCells().map((c) => c % 23).toSet(), {10, 11, 12});
    });
  });

  group('identity', () {
    Signature worn(int rgb, [Region region = Region.arm]) =>
        Signature.read(plain(353, rgb), 353, mapOf(region));

    final players = {
      1: [worn(0xC02020)],
      2: [worn(0x2040C0)],
    };

    test('recognises a sleeve in slightly different light', () {
      final who = Identity.of(worn(0xA81C1C), players);
      expect(who.player, 1);
    });

    test('a colour nobody wears is a miss', () {
      expect(Identity.of(worn(0x20B040), players).player, isNull);
    });

    test('two players in the same colour are a miss, not a guess', () {
      final twins = {
        ...players,
        3: [worn(0xC02020)],
      };
      final who = Identity.of(worn(0xC02020), twins);
      expect(who.player, isNull);
      expect(who.best - who.second, lessThan(Identity.minLead));
    });

    test('a region that was never captured is a miss', () {
      expect(Identity.of(worn(0xC02020, Region.leg), players).player, isNull);
    });

    test('nobody captured, or nothing seen, is a miss', () {
      expect(Identity.of(worn(0xC02020), {}).player, isNull);
      expect(Identity.of(const Signature({}, {}), players).player, isNull);
    });
  });

  group('results', () {
    Shot shot({int? found, Region? region = Region.leg, int ms = 100}) => Shot(
      situation: Situation.armOnly,
      night: false,
      metres: 3,
      model: 'small',
      aimedPlayer: 1,
      aimedRegion: Region.arm,
      foundPlayer: found,
      foundRegion: region,
      closest: 1,
      best: 0.9,
      second: 0.5,
      person: 0.8,
      share: 0.5,
      frameAgeMs: 10,
      cropMs: 1,
      modelMs: 2,
      signatureMs: 3,
      totalMs: ms,
    );

    test('counts wrong players apart from misses', () {
      final line = summaryOf([
        shot(found: 1),
        shot(found: 2),
        shot(),
        shot(region: null, ms: 400),
      ]).single;
      expect(line, contains('(4 shots)'));
      expect(line, contains('body found 75 %'));
      expect(line, contains('right damage 75 %'));
      expect(line, contains('right player 25 %'));
      expect(line, contains('WRONG player 25 %'));
      expect(line, contains('p95 400 ms'));
    });

    test('every row has as many values as the header', () {
      final rows = csvOf([shot(found: 1), shot(region: null)]).split('\n');
      expect(rows.map((r) => r.split(',').length).toSet(), {18});
    });
  });

  group('models', () {
    for (final model in BodyModel.values) {
      test('${model.name} loads and sees nobody in an empty picture', () {
        final reader = BodyReader(model, File(model.asset).readAsBytesSync());
        final frame = bgraFrame(90, 160, (_, _) => 0xB0A496, 0);
        final a = reader.analyse(frame);
        expect(a.target, isNull);
        expect(a.signature.isEmpty, isTrue);
        reader.close();
      });
    }
  });

  test('nothing in the app can store or send a picture', () {
    for (final file in Directory('lib').listSync().whereType<File>()) {
      final code = file.readAsStringSync();
      for (final banned in ['dart:io', 'takePicture', 'http', 'startVideo']) {
        expect(code, isNot(contains(banned)), reason: file.path);
      }
    }
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      isNot(contains('INTERNET')),
    );
  });
}
