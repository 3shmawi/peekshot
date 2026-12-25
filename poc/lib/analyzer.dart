import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_litert/flutter_litert.dart';

import 'body_map.dart';
import 'frame.dart';
import 'signature.dart';

enum BodyModel {
  small('assets/models/bodypix_small.tflite'),
  large('assets/models/bodypix_large.tflite');

  const BodyModel(this.asset);
  final String asset;

  /// The two models were trained with different pixel scales.
  void fill(Float32List input, Uint8List rgb) {
    if (this == small) {
      for (var i = 0; i < rgb.length; i++) {
        input[i] = rgb[i] / 127.5 - 1;
      }
    } else {
      for (var i = 0; i < rgb.length; i += 3) {
        input[i] = rgb[i] - 123.15;
        input[i + 1] = rgb[i + 1] - 115.90;
        input[i + 2] = rgb[i + 2] - 103.06;
      }
    }
  }
}

class Analysis {
  const Analysis({
    required this.target,
    required this.score,
    required this.share,
    required this.signature,
    required this.crop,
    required this.cropMs,
    required this.modelMs,
    required this.signatureMs,
  });

  final Region? target;
  final double score;

  /// Which crop won.
  final double share;
  final Signature signature;

  /// What the model saw, for the small picture on screen.
  final Uint8List crop;
  final int cropMs;
  final int modelMs;
  final int signatureMs;
}

/// Runs one model on both crops. Blocking: use it inside an isolate.
class BodyReader {
  BodyReader(this.model, Uint8List bytes, {int threads = 4})
    : _interpreter = Interpreter.fromBuffer(
        bytes,
        options: InterpreterOptions()..threads = threads,
      ) {
    _interpreter.allocateTensors();
  }

  static const size = 353;

  /// Close, and the full width of the picture.
  static const shares = [0.5, 1.0];

  final BodyModel model;
  final Interpreter _interpreter;

  BodyMap read(Uint8List rgb) {
    final input = Float32List(rgb.length);
    model.fill(input, rgb);
    _interpreter.getInputTensor(0).data = input.buffer.asUint8List();
    _interpreter.invoke();
    late Float32List person;
    late Float32List parts;
    var grid = 0;
    for (final tensor in _interpreter.getOutputTensors()) {
      final values = Float32List.fromList(
        tensor.data.buffer.asFloat32List(
          tensor.data.offsetInBytes,
          tensor.data.lengthInBytes ~/ 4,
        ),
      );
      if (tensor.shape.last == 24) {
        parts = values;
        grid = tensor.shape[1];
      } else {
        person = values;
      }
    }
    return BodyMap(grid: grid, person: person, parts: parts);
  }

  /// [wideOnly] is for capturing a player: the whole body must be in it.
  Analysis analyse(Frame frame, {bool wideOnly = false}) {
    final watch = Stopwatch()..start();
    final sides = wideOnly ? [shares.last] : shares;
    final crops = [for (final s in sides) frame.crop(share: s, size: size)];
    final cropMs = watch.elapsedMilliseconds;
    final maps = crops.map(read).toList();
    final modelMs = watch.elapsedMilliseconds - cropMs;
    var best = 0;
    for (var i = 1; i < maps.length; i++) {
      if (maps[i].centreScore > maps[best].centreScore) best = i;
    }
    final signature = Signature.read(crops[best], size, maps[best]);
    return Analysis(
      target: maps[best].target,
      score: maps[best].centreScore,
      share: sides[best],
      signature: signature,
      crop: crops[best],
      cropMs: cropMs,
      modelMs: modelMs,
      signatureMs: watch.elapsedMilliseconds - cropMs - modelMs,
    );
  }

  void close() => _interpreter.close();
}

/// A [BodyReader] on its own thread, so the preview never freezes.
class Analyzer {
  Analyzer._(this._isolate, this._requests, this._replies);

  static Future<Analyzer> start(BodyModel model, Uint8List bytes) async {
    final port = ReceivePort();
    final replies = StreamIterator<Object?>(port);
    final isolate = await Isolate.spawn(_run, (
      port.sendPort,
      model,
      bytes,
    ), onError: port.sendPort);
    await replies.moveNext();
    final first = replies.current;
    if (first is! SendPort) {
      isolate.kill();
      port.close();
      throw StateError('The model did not start: $first');
    }
    return Analyzer._(isolate, first, replies);
  }

  final Isolate _isolate;
  final SendPort _requests;
  final StreamIterator<Object?> _replies;

  /// One at a time: wait for the answer before asking again.
  Future<Analysis> analyse(Frame frame, {bool wideOnly = false}) async {
    _requests.send((frame, wideOnly));
    await _replies.moveNext();
    final reply = _replies.current;
    if (reply is Analysis) return reply;
    throw StateError('$reply');
  }

  Future<void> close() async {
    _isolate.kill();
    await _replies.cancel();
  }

  static void _run((SendPort, BodyModel, Uint8List) start) {
    final (out, model, bytes) = start;
    final reader = BodyReader(model, bytes);
    final requests = ReceivePort();
    out.send(requests.sendPort);
    requests.listen((message) {
      final (frame, wideOnly) = message as (Frame, bool);
      try {
        out.send(reader.analyse(frame, wideOnly: wideOnly));
      } on Object catch (e) {
        out.send('$e');
      }
    });
  }
}
