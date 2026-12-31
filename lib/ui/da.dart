/// Couleurs, textes, mesures et mouvements de l'appli.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

abstract final class Da {
  static const paper = Color(0xff081218), sky = Color(0xff183447), ground = Color(0xff234a49);
  static const panel = Color(0xff1b252d), blank = Color(0xff323b42);
  static const accent = Color(0xff58b7ff), accent2 = Color(0xff74f0dc), on = Color(0xff101012);
  static const ink = Color(0xffffffff);
  static const danger = Color(0xffe5484d), alert = Color(0xffff5d62), good = Color(0xff35c878);

  /// Blanc, à l'opacité voulue.
  static Color white(double opacity) => Color.fromRGBO(255, 255, 255, opacity);
  static const w86 = Color(0xdbffffff), w84 = Color(0xd6ffffff), w76 = Color(0xc2ffffff), w68 = Color(0xadffffff);
  static const w20 = Color(0x33ffffff), w14 = Color(0x24ffffff), w13 = Color(0x21ffffff), w10 = Color(0x1affffff);

  /// Réservé à l'élément choisi et à la seule action principale d'un écran.
  static const go = CssGradient(115, colors: [accent, accent2]);
  static const sea = CssGradient(155, colors: [sky, ground]);

  static const edge = 14.0;
  static const fast = Duration(milliseconds: 150), move = Duration(milliseconds: 260), slide = Duration(milliseconds: 240);
  static const Curve curve = Cubic(.2, .8, .25, 1), panelCurve = Cubic(.2, .8, .2, 1);

  static const text = TextStyle(
    fontFamily: 'Poppins',
    fontFamilyFallback: ['Segoe UI', 'Roboto', 'Noto Sans', 'sans-serif'],
    fontWeight: FontWeight.w500,
    fontSize: 14,
    height: 1.5,
    color: ink,
    decoration: TextDecoration.none,
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: 0,
  );
  static final bold = text.copyWith(fontWeight: FontWeight.w600);
  static final soft = text.copyWith(color: w68);
  static final row = text.copyWith(height: 1.36);
  static final rowSoft = row.copyWith(color: w68);
  static final time = soft.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  static const shadow = [Shadow(color: Color(0x8c081218), blurRadius: 12, offset: Offset(0, 1))];
  static final title = text.copyWith(fontSize: 24, height: 1.22, fontWeight: FontWeight.w600, shadows: shadow);
  static final panelTitle = text.copyWith(fontSize: 21, height: 1.3, fontWeight: FontWeight.w600);
  static final section = text.copyWith(fontSize: 16, height: 1.4, fontWeight: FontWeight.w600);

  /// Marges d'une page : 14 sur téléphone, 24 sur grand écran.
  static bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;
}

/// Dégradé dont l'angle se lit comme en CSS : 0 vers le haut, 90 vers la droite.
class CssGradient extends Gradient {
  const CssGradient(this.degrees, {required super.colors, super.stops});

  final double degrees;

  @override
  Shader createShader(Rect rect, {TextDirection? textDirection}) {
    final a = degrees * math.pi / 180, dx = math.sin(a), dy = -math.cos(a);
    final half = (rect.width * dx.abs() + rect.height * dy.abs()) / 2;
    final d = Offset(dx, dy) * half;
    return ui.Gradient.linear(rect.center - d, rect.center + d, colors, stops);
  }

  @override
  CssGradient scale(double factor) =>
      CssGradient(degrees, colors: [for (final c in colors) Color.lerp(null, c, factor)!], stops: stops);

  @override
  CssGradient withOpacity(double opacity) =>
      CssGradient(degrees, colors: [for (final c in colors) c.withValues(alpha: opacity)], stops: stops);

  @override
  Gradient? lerpFrom(Gradient? a, double t) => a is CssGradient && a.colors.length == colors.length
      ? CssGradient(ui.lerpDouble(a.degrees, degrees, t)!,
          colors: [for (var i = 0; i < colors.length; i++) Color.lerp(a.colors[i], colors[i], t)!], stops: stops)
      : super.lerpFrom(a, t);
}
