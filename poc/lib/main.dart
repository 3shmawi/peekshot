import 'dart:async';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'analyzer.dart';
import 'body_map.dart';
import 'frame.dart';
import 'results.dart';
import 'signature.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
  );
  runApp(
    MaterialApp(
      title: 'Peekshot PoC',
      theme: ThemeData.dark(useMaterial3: true),
      home: const PocScreen(),
    ),
  );
}

class PocScreen extends StatefulWidget {
  const PocScreen({super.key});

  @override
  State<PocScreen> createState() => _PocScreenState();
}

class _PocScreenState extends State<PocScreen> with WidgetsBindingObserver {
  static const _players = 8;

  CameraController? _camera;
  Analyzer? _analyzer;
  BodyModel _model = BodyModel.small;
  String? _error;
  bool _busy = true;

  CameraImage? _latest;
  final _latestAge = Stopwatch();

  /// player -> views, separately by day and by torch.
  final _signatures = {
    false: <int, List<Signature>>{},
    true: <int, List<Signature>>{},
  };
  final _shots = <Shot>[];

  bool _capture = true;
  bool _torch = false;
  int _player = 1;
  Region _region = Region.arm;
  Situation _situation = Situation.armOnly;
  int _metres = 3;
  String _message = 'Capture each player: front, back and both sides.';
  ui.Image? _seen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_camera?.dispose());
    unawaited(_analyzer?.close());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final camera = _camera;
      _latest = null;
      setState(() {
        _camera = null;
        _torch = false;
      });
      unawaited(camera?.dispose());
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      unawaited(_open());
    }
  }

  Future<void> _open() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_analyzer == null) await _loadModel();
      final cameras = await availableCameras();
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      final camera = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.iOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );
      await camera.initialize();
      await camera.startImageStream((image) {
        _latest = image;
        _latestAge
          ..reset()
          ..start();
      });
      if (!mounted) {
        await camera.dispose();
        return;
      }
      setState(() => _camera = camera);
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadModel() async {
    final data = await rootBundle.load(_model.asset);
    await _analyzer?.close();
    _analyzer = await Analyzer.start(_model, data.buffer.asUint8List());
  }

  Future<void> _switchModel() async {
    setState(() => _busy = true);
    _model = _model == BodyModel.small ? BodyModel.large : BodyModel.small;
    try {
      await _loadModel();
      _message = 'Model: ${_model.name}. Capture the players again.';
      for (final s in _signatures.values) {
        s.clear();
      }
    } on Object catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _switchTorch() async {
    try {
      await _camera?.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      setState(() => _torch = !_torch);
    } on CameraException catch (e) {
      setState(() => _message = 'Torch: ${e.description}');
    }
  }

  Frame _frameOf(CameraImage image) => Frame(
    width: image.width,
    height: image.height,
    planes: [for (final p in image.planes) p.bytes],
    rowStrides: [for (final p in image.planes) p.bytesPerRow],
    pixelStrides: [for (final p in image.planes) p.bytesPerPixel ?? 1],
    bgra: image.format.group == ImageFormatGroup.bgra8888,
    // iPhones deliver portrait frames already upright.
    quarterTurns: image.width > image.height
        ? _camera!.description.sensorOrientation ~/ 90
        : 0,
  );

  Future<void> _fire() async {
    final image = _latest;
    final analyzer = _analyzer;
    if (_busy || image == null || analyzer == null) return;
    final age = _latestAge.elapsedMilliseconds;
    final watch = Stopwatch()..start();
    setState(() => _busy = true);
    unawaited(HapticFeedback.mediumImpact());
    try {
      final a = await analyzer.analyse(_frameOf(image), wideOnly: _capture);
      final known = _signatures[_torch]!;
      if (_capture) {
        final parts = a.signature.regions.keys.map((r) => r.name).join(', ');
        if (a.target == null) {
          _message = 'No body under the crosshair. Try again.';
        } else {
          final views = known.putIfAbsent(_player, () => [])..add(a.signature);
          _message = 'P$_player view ${views.length}: $parts';
        }
      } else {
        final who = Identity.of(a.signature, known);
        final empty = _situation == Situation.empty;
        final shot = Shot(
          situation: _situation,
          night: _torch,
          metres: _metres,
          model: _model.name,
          aimedPlayer: empty ? null : _player,
          aimedRegion: empty ? null : _region,
          foundPlayer: a.target == null ? null : who.player,
          foundRegion: a.target,
          closest: who.closest,
          best: who.best,
          second: who.second,
          person: a.score,
          share: a.share,
          frameAgeMs: age,
          cropMs: a.cropMs,
          modelMs: a.modelMs,
          signatureMs: a.signatureMs,
          totalMs: watch.elapsedMilliseconds,
        );
        _shots.add(shot);
        final verdict = shot.wrongPlayer
            ? 'WRONG PLAYER: P${shot.foundPlayer}'
            : shot.foundPlayer != null
            ? 'HIT P${shot.foundPlayer}'
            : 'MISS (closest P${shot.closest ?? '-'})';
        _message =
            '$verdict · ${a.target?.name ?? 'no body'} · '
            '${who.best.toStringAsFixed(2)} vs '
            '${who.second.toStringAsFixed(2)} · ${shot.totalMs} ms';
      }
      final seen = await _picture(a.crop);
      _seen?.dispose();
      _seen = seen;
    } on Object catch (e) {
      _message = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<ui.Image> _picture(Uint8List rgb) {
    final rgba = Uint8List(rgb.length ~/ 3 * 4);
    for (var i = 0, o = 0; i < rgb.length; i += 3, o += 4) {
      rgba[o] = rgb[i];
      rgba[o + 1] = rgb[i + 1];
      rgba[o + 2] = rgb[i + 2];
      rgba[o + 3] = 255;
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      BodyReader.size,
      BodyReader.size,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  Future<void> _showResults() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in summaryOf(_shots))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(line),
              ),
            if (_shots.isEmpty) const Text('No shots yet.'),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: _shots.isEmpty
                      ? null
                      : () => Clipboard.setData(
                          ClipboardData(text: csvOf(_shots)),
                        ),
                  child: const Text('Copy all numbers'),
                ),
                TextButton(
                  onPressed: _shots.isEmpty
                      ? null
                      : () {
                          setState(_shots.removeLast);
                          Navigator.pop(context);
                        },
                  child: const Text('Undo last shot'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _pick<T>(
    T value,
    List<T> all,
    String Function(T) label,
    void Function(T) set,
  ) => DropdownButton<T>(
    value: value,
    items: [
      for (final v in all) DropdownMenuItem(value: v, child: Text(label(v))),
    ],
    onChanged: (v) => setState(() => set(v as T)),
  );

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
              FilledButton(onPressed: _open, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    final views = _signatures[_torch]![_player]?.length ?? 0;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (camera != null) CameraPreview(camera),
                  const Icon(Icons.add, size: 40, color: Colors.greenAccent),
                  if (_seen != null)
                    Positioned(
                      left: 8,
                      top: 8,
                      width: 96,
                      height: 96,
                      child: RawImage(image: _seen),
                    ),
                  if (_busy)
                    const Positioned(
                      right: 16,
                      top: 16,
                      child: CircularProgressIndicator(),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_message, textAlign: TextAlign.center),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              children: [
                _pick(
                  _player,
                  [for (var i = 1; i <= _players; i++) i],
                  (p) => 'P$p',
                  (p) => _player = p,
                ),
                if (_capture)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('$views views (${_torch ? 'torch' : 'day'})'),
                  )
                else ...[
                  _pick(
                    _situation,
                    Situation.values,
                    (s) => s.name,
                    (s) => _situation = s,
                  ),
                  _pick(
                    _region,
                    Region.values,
                    (r) => r.name,
                    (r) => _region = r,
                  ),
                  _pick(
                    _metres,
                    [for (var i = 1; i <= 12; i++) i],
                    (m) => '$m m',
                    (m) => _metres = m,
                  ),
                ],
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _capture = !_capture),
                  child: Text(_capture ? 'Go to shooting' : 'Go to capture'),
                ),
                IconButton(
                  tooltip: 'Torch',
                  onPressed: _busy ? null : _switchTorch,
                  icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
                ),
                TextButton(
                  onPressed: _busy ? null : _switchModel,
                  child: Text('Model: ${_model.name}'),
                ),
                TextButton(
                  onPressed: _showResults,
                  child: Text('Results ${_shots.length}'),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                height: 72,
                child: FilledButton(
                  onPressed: _busy || camera == null ? null : _fire,
                  child: Text(_capture ? 'CAPTURE P$_player' : 'FIRE'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
