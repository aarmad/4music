/// Grande pochette fondue dans le décor.
///
/// Les fondus sont calculés une seule fois par pochette, puis gardés sous
/// forme d'image : le décor peut bouger derrière sans rien recalculer.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../app/services.dart';
import 'da.dart';

/// Façon dont l'image s'efface dans le décor.
enum ArtShape {
  /// Coin haut droit de l'accueil : bords gauche et bas fondus.
  corner,

  /// Même chose sur grand écran, avec un voile à gauche pour le texte.
  wideCorner,

  /// Haut du lecteur : seul le bas est fondu.
  top,

  /// Lecteur plein écran d'un ordinateur : à gauche, fondu vers la droite,
  /// assombri en bas pour le titre.
  side,
}

class Art extends StatefulWidget {
  const Art(this.cover, {super.key, required this.shape, this.alignment = Alignment.center, this.label});

  final String? cover;
  final ArtShape shape;
  final Alignment alignment;
  final String? label;

  @override
  State<Art> createState() => _ArtState();
}

class _ArtState extends State<Art> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 500), value: 1);
  ui.Image? _now, _before;
  String? _key;
  Size _size = Size.zero;
  double _ratio = 1;

  static final LinkedHashMap<String, ui.Image> _made = LinkedHashMap();

  @override
  void didUpdateWidget(Art old) {
    super.didUpdateWidget(old);
    if (old.cover != widget.cover || old.shape != widget.shape) _load();
  }

  Future<void> _load() async {
    if (_size.isEmpty) return;
    final file = context.library.cover(widget.cover);
    final key = file == null ? 'rien' : '${widget.cover}|${widget.shape.name}|${_size.width.round()}x${_size.height.round()}|$_ratio';
    if (key == _key) return;
    _key = key;
    if (file == null) return _show(null);
    final kept = _made.remove(key);
    if (kept != null) {
      _made[key] = kept;
      return _show(kept.clone());
    }
    ui.Image? made;
    try {
      made = await _compose(FileImage(file), _size, _ratio, widget.shape, widget.alignment);
    } on Object catch (e) {
      debugPrint('Pochette illisible : $e');
    }
    if (made == null) {
      if (mounted && key == _key) _show(null);
      return;
    }
    _made[key] = made;
    while (_made.length > 8) {
      _made.remove(_made.keys.first)!.dispose();
    }
    if (mounted && key == _key) _show(made.clone());
  }

  void _show(ui.Image? next) {
    if (!mounted) {
      next?.dispose();
      return;
    }
    setState(() {
      _before?.dispose();
      _before = _now;
      _now = next;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _now?.dispose();
    _before?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = box.biggest, ratio = MediaQuery.devicePixelRatioOf(context);
        if (size != _size || ratio != _ratio) {
          _size = size;
          // Assez fin pour l'œil, sans remplir la mémoire sur les grands écrans.
          _ratio = ratio.clamp(1, 2).toDouble();
          scheduleMicrotask(() {
            if (mounted) _load();
          });
        }
        return IgnorePointer(
          child: Semantics(
            image: widget.label != null,
            label: widget.label,
            child: CustomPaint(size: size, painter: _ArtPainter(_fade, _now, _before)),
          ),
        );
      });
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.fade, this.now, this.before) : super(repaint: fade);

  final Animation<double> fade;
  final ui.Image? now, before;

  @override
  void paint(Canvas canvas, Size size) {
    void draw(ui.Image? image, double opacity) {
      if (image == null || opacity <= 0) return;
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Offset.zero & size,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, opacity),
      );
    }

    draw(before, 1 - fade.value);
    draw(now, fade.value);
  }

  @override
  bool shouldRepaint(_ArtPainter old) => old.now != now || old.before != before;
}

Future<ui.Image> _decode(ImageProvider provider, int width) {
  final done = Completer<ui.Image>();
  final stream = ResizeImage(provider, width: width, height: width, policy: ResizeImagePolicy.fit).resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    if (!done.isCompleted) done.complete(info.image.clone());
    info.dispose();
    stream.removeListener(listener);
  }, onError: (e, s) {
    if (!done.isCompleted) done.completeError(e, s);
    stream.removeListener(listener);
  });
  stream.addListener(listener);
  return done.future;
}

Future<ui.Image> _compose(ImageProvider provider, Size size, double ratio, ArtShape shape, Alignment alignment) async {
  final src = await _decode(provider, (size.longestSide * ratio).round().clamp(64, 1600));
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(ratio);
  final rect = Offset.zero & size;
  final fitted = applyBoxFit(BoxFit.cover, Size(src.width.toDouble(), src.height.toDouble()), size);
  canvas.drawImageRect(
    src,
    alignment.inscribe(fitted.source, Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble())),
    rect,
    Paint()..filterQuality = FilterQuality.high,
  );

  void veil(List<Color> colors, List<double> stops, {bool across = false}) => canvas.drawRect(
        rect,
        Paint()..shader = ui.Gradient.linear(Offset.zero, across ? Offset(size.width, 0) : Offset(0, size.height), colors, stops),
      );
  void mask(List<double> alphas, List<double> stops, {bool across = false}) => canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(
            Offset.zero,
            across ? Offset(size.width, 0) : Offset(0, size.height),
            [for (final a in alphas) Color.fromRGBO(0, 0, 0, a)],
            stops,
          ),
      );

  Color paper(double a) => Da.paper.withValues(alpha: a);
  switch (shape) {
    case ArtShape.corner:
      canvas.drawRect(rect, Paint()..color = const Color(0x29000000));
      veil([paper(.62), paper(0)], const [0, .4]);
      mask(const [0, .3, 1], const [0, .22, .5], across: true);
      mask(const [1, .42, 0], const [.42, .66, .86]);
    case ArtShape.wideCorner:
      canvas.drawRect(rect, Paint()..color = const Color(0x29000000));
      veil([paper(.62), paper(0)], const [0, .29]);
      veil([paper(.43), paper(0)], const [0, .55], across: true);
      mask(const [0, .3, 1], const [0, .22, .5], across: true);
      mask(const [1, .42, 0], const [.42, .72, 1]);
    case ArtShape.top:
      veil([paper(.5), paper(0)], const [0, .29]);
      mask(const [1, .42, 0], const [.42, .66, .84]);
    case ArtShape.side:
      canvas.drawRect(rect, Paint()..color = const Color(0x1f000000));
      veil([paper(.5), paper(0)], const [0, .24]);
      veil([paper(0), paper(.72)], const [.5, 1]);
      mask(const [1, .42, 0], const [.5, .76, 1], across: true);
      mask(const [1, .55, 0], const [.62, .84, 1]);
  }
  final picture = recorder.endRecording();
  final out = await picture.toImage((size.width * ratio).round(), (size.height * ratio).round());
  picture.dispose();
  src.dispose();
  return out;
}
