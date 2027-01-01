/// Icônes de l'appli : formes pleines et arrondies, deux tons, cerne gris.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:path_parsing/path_parsing.dart';

import 'da.dart';

enum AppIcons {
  back, down, note, pc, phone, plus, minus, cloud, play, pause, search, downloaded, trash, handle, queue, //
  edit, previous, next, heart, heartFull, shuffle, repeat, repeatOne, moon, gear, more, close, check, disc, artist,
  clock, sort, volume, mute, addTo, lyrics, chart, folder, image, mix, restore, alert, update, share, expand, sliders,
}

/// Une forme : un tracé plein, ou un trait épais.
class _Shape {
  _Shape(this.path, {this.second = false, this.line = 0});

  final Path path;
  final bool second;

  /// Épaisseur du trait, ou 0 pour une forme pleine.
  final double line;
}

class _Sink extends PathProxy {
  final Path path = Path();
  @override
  void close() => path.close();
  @override
  void cubicTo(double x1, double y1, double x2, double y2, double x3, double y3) => path.cubicTo(x1, y1, x2, y2, x3, y3);
  @override
  void lineTo(double x, double y) => path.lineTo(x, y);
  @override
  void moveTo(double x, double y) => path.moveTo(x, y);
}

Path parsePath(String data) {
  final sink = _Sink();
  writeSvgPathDataToPath(data, sink);
  return sink.path;
}

_Shape _p(String data, {bool b = false}) => _Shape(parsePath(data), second: b);
_Shape _r(double x, double y, double w, double h, double r, {bool b = false}) =>
    _Shape(Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r))), second: b);
_Shape _l(String data, double width, {bool b = false}) => _Shape(parsePath(data), line: width, second: b);
_Shape _c(double x, double y, double r, {bool b = false}) => _Shape(Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: r)), second: b);

const _heart = 'M12 21c-.7 0-1.3-.3-1.8-.7l-6-5.9A6.3 6.3 0 0 1 12 4.6a6.3 6.3 0 0 1 7.8 9.8l-6 5.9c-.5.4-1.1.7-1.8.7z';

Path _gear() {
  var out = Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 7.4));
  final tooth = RRect.fromRectAndRadius(const Rect.fromLTWH(-2.3, -10.4, 4.6, 20.8), const Radius.circular(1.9));
  for (var i = 0; i < 4; i++) {
    final m = Matrix4.translationValues(12, 12, 0)..rotateZ(i * math.pi / 4);
    out = Path.combine(PathOperation.union, out, (Path()..addRRect(tooth)).transform(m.storage));
  }
  return _hole(out, Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3.1)));
}

Path _hole(Path outer, Path inner) => Path.combine(PathOperation.difference, outer, inner);

Path _ringed(String data, double scale) {
  final outer = parsePath(data);
  final c = outer.getBounds().center;
  final m = Matrix4.translationValues(c.dx, c.dy, 0)
    ..scaleByDouble(scale, scale, 1, 1)
    ..translateByDouble(-c.dx, -c.dy, 0, 1);
  return _hole(outer, outer.transform(m.storage));
}

List<_Shape> _draw(AppIcons icon) => switch (icon) {
      AppIcons.back => [_p('M15.8 4.1a2.3 2.3 0 0 1 0 3.2L11.1 12l4.7 4.7a2.3 2.3 0 0 1-3.2 3.2l-6.3-6.3a2.3 2.3 0 0 1 0-3.2l6.3-6.3a2.3 2.3 0 0 1 3.2 0z')],
      AppIcons.down => [_p('M4.1 8.2a2.3 2.3 0 0 1 3.2 0L12 12.9l4.7-4.7a2.3 2.3 0 0 1 3.2 3.2l-6.3 6.3a2.3 2.3 0 0 1-3.2 0l-6.3-6.3a2.3 2.3 0 0 1 0-3.2z')],
      AppIcons.note => [_p('M9.2 5.9a2 2 0 0 1 1.6-2l7-1.4a2 2 0 0 1 2.4 2v11a3.6 3.6 0 1 1-4-3.6V8.3l-3 .6v8.7a3.6 3.6 0 1 1-4-3.6z')],
      AppIcons.pc => [_r(2.4, 3.8, 19.2, 12.4, 2.9), _r(6.6, 18, 10.8, 3.8, 1.9, b: true)],
      AppIcons.phone => [_r(5.8, 1.8, 12.4, 20.4, 3.4), _r(9.4, 16.8, 5.2, 2.6, 1.3, b: true)],
      AppIcons.plus => [_p('M9.7 5.4a2.3 2.3 0 0 1 4.6 0v4.3h4.3a2.3 2.3 0 0 1 0 4.6h-4.3v4.3a2.3 2.3 0 0 1-4.6 0v-4.3H5.4a2.3 2.3 0 0 1 0-4.6h4.3z')],
      AppIcons.minus => [_r(3.6, 9.7, 16.8, 4.6, 2.3)],
      AppIcons.cloud => [_p('M7 19.4a5 5 0 0 1-.7-9.95A6 6 0 0 1 17.8 8.5a5.5 5.5 0 0 1-.6 10.9z')],
      AppIcons.play => [_p('M9.45 4.04L19.76 10.01A2.3 2.3 0 0 1 19.76 13.99L9.45 19.96A2.7 2.7 0 0 1 5.4 17.62L5.4 6.38A2.7 2.7 0 0 1 9.45 4.04Z')],
      AppIcons.pause => [_r(4.8, 4, 5.6, 16, 2.3), _r(13.6, 4, 5.6, 16, 2.3)],
      AppIcons.search => [
          _p('M5.5 10.3A4.8 4.8 0 0 1 15.1 10.3A4.8 4.8 0 0 1 5.5 10.3Z', b: true),
          _p('M2.2 10.3A8.1 8.1 0 0 1 18.4 10.3A8.1 8.1 0 0 1 2.2 10.3ZM5.5 10.3A4.8 4.8 0 0 0 15.1 10.3A4.8 4.8 0 0 0 5.5 10.3ZM18.08 15.12L21.48 18.52A2.1 2.1 0 0 1 18.52 21.48L15.12 18.08A2.1 2.1 0 0 1 18.08 15.12Z'),
        ],
      AppIcons.downloaded || AppIcons.update => [
          _p('M9.7 4.6a2.3 2.3 0 0 1 4.6 0v5l1.2-1.2a2.3 2.3 0 0 1 3.2 3.2l-5.1 5.1a2.3 2.3 0 0 1-3.2 0l-5.1-5.1a2.3 2.3 0 0 1 3.2-3.2l1.2 1.2z'),
          _r(4.4, 18.4, 15.2, 3.8, 1.9, b: true),
        ],
      AppIcons.trash => [
          _p('M5.2 8.6h13.6l-.9 10.2a2.9 2.9 0 0 1-2.9 2.6H9a2.9 2.9 0 0 1-2.9-2.6z'),
          _p('M9 3.9A1.9 1.9 0 0 1 10.9 2h2.2A1.9 1.9 0 0 1 15 3.9h3.4a1.9 1.9 0 0 1 0 3.8H5.6a1.9 1.9 0 0 1 0-3.8z', b: true),
        ],
      AppIcons.handle => [_r(2.5, 5.2, 19, 5, 2.5), _r(2.5, 13.8, 19, 5, 2.5, b: true)],
      AppIcons.queue => [_r(2.5, 3.6, 19, 4.4, 2.2), _r(2.5, 9.8, 19, 4.4, 2.2, b: true), _r(2.5, 16, 11.5, 4.4, 2.2, b: true)],
      AppIcons.edit => [
          _p('M12.9 6.7l4.4 4.4-7.6 7.6c-.3.3-.7.5-1.1.6l-3.4.7a1 1 0 0 1-1.2-1.2l.7-3.4c.1-.4.3-.8.6-1.1z'),
          _p('M15.6 3.9a2.6 2.6 0 0 1 3.7 0l.8.8a2.6 2.6 0 0 1 0 3.7L18.4 10 14 5.6z', b: true),
        ],
      AppIcons.previous => [
          _p('M17.2 5.3l-6.9 5a2.1 2.1 0 0 0 0 3.4l6.9 5a2.1 2.1 0 0 0 3.3-1.7V7a2.1 2.1 0 0 0-3.3-1.7z'),
          _r(3.6, 4.9, 4.4, 14.2, 2.1, b: true),
        ],
      AppIcons.next => [
          _p('M6.8 5.3l6.9 5a2.1 2.1 0 0 1 0 3.4l-6.9 5A2.1 2.1 0 0 1 3.5 17V7a2.1 2.1 0 0 1 3.3-1.7z'),
          _r(16, 4.9, 4.4, 14.2, 2.1, b: true),
        ],
      AppIcons.heart => [_Shape(_ringed(_heart, .56))],
      AppIcons.heartFull => [_p(_heart)],
      AppIcons.shuffle => [
          _l('M3.8 17h2.4c1.9 0 3.2-1 4.2-2.6l2-3.6C13.500 9 14.8 7.500 17 7.500h2.400', 3.6, b: true),
          _l('M3.8 7.500h2.400c1.700 0 2.900.700 3.800 2M13.300 14.900c.900 1.300 2.100 2.100 3.900 2.100h2.200', 3.6),
          _l('M17.600 4.500l3 3-3 3', 3.4, b: true),
          _l('M17.600 14l3 3-3 3', 3.4),
        ],
      AppIcons.repeat => _loop(),
      AppIcons.repeatOne => [..._loop(), _l('M11.400 10.700l1.300-.800v4.700', 2.800)],
      AppIcons.moon => [_p('M20.600 14.300A9.300 9.300 0 0 1 9.700 3.400a1.200 1.200 0 0 0-1.600-1.300 10.400 10.400 0 1 0 13.800 13.800 1.200 1.200 0 0 0-1.300-1.600z')],
      AppIcons.gear => [_Shape(_gear())],
      AppIcons.more => [_c(4.4, 12, 2.6), _c(12, 12, 2.6), _c(19.6, 12, 2.6)],
      AppIcons.close => [_l('M6.200 6.200l11.600 11.600M17.800 6.200L6.200 17.800', 4.4)],
      AppIcons.check => [_l('M4.900 12.800l4.600 4.500L19.200 7.200', 4.6)],
      AppIcons.disc => [
          _Shape(_hole(Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 10)), Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3.6)))),
          _c(12, 12, 1.7, b: true),
        ],
      AppIcons.artist => [_p('M3.800 19.300c0-3.500 3.600-5.900 8.200-5.900s8.200 2.400 8.200 5.900a2.200 2.200 0 0 1-2.200 2.200H6a2.200 2.200 0 0 1-2.200-2.200z', b: true), _c(12, 7.200, 4.700)],
      AppIcons.clock => [
          _Shape(_hole(Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 10.2)), Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 6.6)))),
          _l('M12 8.600V12l2.300 1.800', 2.8, b: true),
        ],
      AppIcons.sort => [_r(2.5, 3.8, 19, 4.4, 2.2), _r(5.5, 9.8, 13, 4.4, 2.2, b: true), _r(8.6, 15.8, 6.8, 4.4, 2.2, b: true)],
      AppIcons.volume => [_speaker, _l('M17.900 8.400a5.400 5.400 0 0 1 0 7.200', 3.2, b: true)],
      AppIcons.mute => [_speaker, _l('M17.400 9.700l4 4.600M21.400 9.700l-4 4.600', 2.8, b: true)],
      AppIcons.addTo => [
          _r(2.2, 4, 15.6, 4.4, 2.2),
          _r(2.2, 10.4, 9.6, 4.4, 2.2, b: true),
          _l('M17.200 12.600v7.600M13.400 16.400H21', 3.6),
        ],
      AppIcons.lyrics => [_l('M5 11.300a7 7 0 0 0 14 0M12 18.300v2.400', 3.2, b: true), _r(8.1, 1.8, 7.8, 13, 3.9)],
      AppIcons.chart => [_r(2.8, 12.2, 5, 8.8, 2), _r(9.5, 3.4, 5, 17.6, 2), _r(16.2, 8.2, 5, 12.8, 2, b: true)],
      AppIcons.folder => [_p('M2.400 7.200a2.900 2.900 0 0 1 2.900-2.900h3.300c.8 0 1.500.300 2 .900l1.200 1.300h6.900a2.900 2.900 0 0 1 2.900 2.900v7.500a2.900 2.900 0 0 1-2.900 2.900H5.300a2.900 2.900 0 0 1-2.900-2.900z')],
      AppIcons.image => [
          _r(2.2, 3.6, 19.6, 16.8, 3.6),
          _p('M5.200 16.600l4.300-5a1.700 1.700 0 0 1 2.600 0l1.900 2.300 1-1.100a1.700 1.700 0 0 1 2.500 0l2.300 2.700a1.200 1.200 0 0 1-.9 2H6.100a1.200 1.200 0 0 1-.9-1.900z', b: true),
        ],
      AppIcons.mix => [
          _p('M10 3.200a1.200 1.200 0 0 1 2.200 0l1.600 4.200c.2.500.6.900 1.100 1.100l4.200 1.600a1.200 1.200 0 0 1 0 2.200l-4.200 1.600c-.5.200-.9.600-1.100 1.100l-1.600 4.200a1.200 1.200 0 0 1-2.200 0L8.400 15c-.2-.5-.6-.9-1.100-1.100l-4.200-1.600a1.200 1.200 0 0 1 0-2.200l4.200-1.600c.5-.2.900-.6 1.100-1.100z'),
          _c(19.400, 18.900, 2.400, b: true),
        ],
      AppIcons.restore => [_l('M5.400 9.200h9a5 5 0 0 1 0 10H9.200', 3.8), _l('M9 5L4.800 9.200 9 13.400', 3.8, b: true)],
      AppIcons.alert => [
          _p('M9.800 4a2.500 2.500 0 0 1 4.400 0l7.300 13.200a2.500 2.500 0 0 1-2.200 3.700H4.700a2.500 2.500 0 0 1-2.200-3.700z'),
          _l('M12 9.400v3.800M12 17v.1', 2.600, b: true),
        ],
      AppIcons.expand => [
          _l('M13.600 4.800h5.600v5.600M18.600 5.400l-5 5', 3.8),
          _l('M10.400 19.200H4.800v-5.600M5.400 18.600l5-5', 3.8, b: true),
        ],
      AppIcons.sliders => [
          for (final x in const [3.8, 10.4, 17.0]) _r(x, 2.4, 3.2, 19.2, 1.6, b: true),
          _r(2.2, 11.8, 6.4, 6.4, 3.2),
          _r(8.8, 4.6, 6.4, 6.4, 3.2),
          _r(15.4, 9.6, 6.4, 6.4, 3.2),
        ],
      AppIcons.share => [_p('M12 2.200a2.200 2.200 0 0 1 1.600.700l4 4a2.200 2.200 0 0 1-3.300 3.200v5.200a2.300 2.300 0 0 1-4.600 0v-5.200a2.200 2.200 0 0 1-3.300-3.200l4-4a2.200 2.200 0 0 1 1.600-.700z'), _r(4.4, 18.6, 15.2, 3.8, 1.9, b: true)],
    };

final _speaker = _p('M2.400 10.100a1.900 1.900 0 0 1 1.900-1.900h2.500l4.300-3.900a1.700 1.700 0 0 1 2.900 1.200v13a1.700 1.700 0 0 1-2.900 1.200l-4.300-3.900H4.300a1.900 1.900 0 0 1-1.900-1.900z');

List<_Shape> _loop() => [
      _l('M20.200 12.800v1.200a4 4 0 0 1-4 4H6.200', 3.6, b: true),
      _l('M8.400 14.900L5.200 18l3.200 3.100', 3.4, b: true),
      _l('M3.800 11.200V10a4 4 0 0 1 4-4h10', 3.6),
      _l('M15.600 2.900L18.800 6l-3.200 3.100', 3.4),
    ];

final Map<AppIcons, List<_Shape>> _cache = {};

class AppIcon extends StatelessWidget {
  const AppIcon(this.icon, {super.key, this.size = 24, this.onGradient = false, this.color, this.plain = false});

  final AppIcons icon;
  final double size;

  /// Version sombre, posée sur le dégradé de l'accent.
  final bool onGradient;

  /// Remplace le blanc de la forme.
  final Color? color;

  /// Sans cerne, pour les très petites tailles.
  final bool plain;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _IconPainter(icon, onGradient, color, plain)),
      );
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.icon, this.dark, this.color, this.plain);

  final AppIcons icon;
  final bool dark, plain;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    final shapes = _cache[icon] ??= _draw(icon);
    final first = color ?? (dark ? Da.on : Da.ink);
    final second = color != null ? Color.lerp(color, const Color(0xff000000), .23)! : (dark ? const Color(0xff264259) : const Color(0xffc4c6c8));
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true
      ..color = dark ? const Color(0xff3d78a5) : const Color(0xff82878c);
    final fill = Paint()
      ..isAntiAlias = true
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    // Le dessin tient dans 24 unités, avec 1,4 de marge pour le cerne.
    canvas.scale(size.width / 26.8);
    canvas.translate(1.4, 1.4);
    for (final s in shapes) {
      if (!plain) canvas.drawPath(s.path, edge..strokeWidth = s.line + 2.8);
      fill
        ..color = s.second ? second : first
        ..style = s.line > 0 ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeWidth = s.line;
      canvas.drawPath(s.path, fill);
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.icon != icon || old.dark != dark || old.color != color || old.plain != plain;
}
