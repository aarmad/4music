/// Briques communes : zones cliquables, verre, boutons, choix, champs.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'da.dart';
import 'icons.dart';

typedef TapBuilder = Widget Function(BuildContext context, bool lit);

/// Zone cliquable : souris, doigt et clavier, avec le même retour partout.
/// `lit` est vrai au survol et à l'appui.
class Tap extends StatefulWidget {
  const Tap({
    super.key,
    required this.onTap,
    required this.builder,
    this.onLongPress,
    this.onMenu,
    this.onDouble,
    this.label,
    this.tooltip,
    this.radius = 14,
    this.selected,
    this.enabled = true,
    this.exclude = false,
    this.autofocus = false,
  });

  final VoidCallback? onTap, onLongPress, onDouble;

  /// Clic droit, avec la position de la souris.
  final void Function(Offset at)? onMenu;
  final TapBuilder builder;

  /// Nom lu par les lecteurs d'écran, quand le contenu ne suffit pas.
  final String? label;
  final String? tooltip;
  final double radius;
  final bool? selected;
  final bool enabled, exclude, autofocus;

  @override
  State<Tap> createState() => _TapState();
}

class _TapState extends State<Tap> {
  bool _hover = false, _down = false, _focus = false;

  bool get _on => widget.enabled && (widget.onTap != null || widget.onLongPress != null);

  @override
  Widget build(BuildContext context) {
    Widget child = widget.builder(context, _on && (_hover || _down));
    if (_focus) {
      child = CustomPaint(foregroundPainter: _FocusRing(widget.radius), child: child);
    }
    child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _on ? widget.onTap : null,
      onDoubleTap: _on ? widget.onDouble : null,
      onLongPress: _on && widget.onLongPress != null
          ? () {
              HapticFeedback.mediumImpact();
              widget.onLongPress!();
            }
          : null,
      onSecondaryTapUp: widget.onMenu == null ? null : (d) => widget.onMenu!(d.globalPosition),
      onTapDown: _on ? (_) => _press(true) : null,
      onTapUp: _on ? (_) => _press(false) : null,
      onTapCancel: _on ? () => _press(false) : null,
      excludeFromSemantics: true,
      child: child,
    );
    if (widget.tooltip != null) child = Tooltip(message: widget.tooltip, waitDuration: const Duration(milliseconds: 500), excludeFromSemantics: true, child: child);
    return FocusableActionDetector(
      enabled: _on,
      autofocus: widget.autofocus,
      mouseCursor: _on ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap?.call();
          return null;
        }),
      },
      child: Semantics(
        button: true,
        enabled: _on,
        selected: widget.selected,
        label: widget.label ?? widget.tooltip,
        excludeSemantics: widget.exclude || widget.label != null || widget.tooltip != null,
        onTap: _on ? widget.onTap : null,
        onLongPress: _on ? widget.onLongPress : null,
        child: child,
      ),
    );
  }

  void _press(bool v) {
    if (mounted && v != _down) setState(() => _down = v);
  }
}

/// Anneau visible au clavier seulement : 3 px du fond, puis 3 px d'accent.
class _FocusRing extends CustomPainter {
  const _FocusRing(this.radius);

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    void ring(double out, Color color) => canvas.drawRRect(
          RRect.fromRectAndRadius((Offset.zero & size).inflate(out), Radius.circular(radius + out)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = color,
        );
    ring(1.5, Da.panel);
    ring(4.5, Da.accent);
  }

  @override
  bool shouldRepaint(_FocusRing old) => old.radius != radius;
}

/// Liseré clair des surfaces : contour à 13 % et reflet en haut à 14 %.
class Rim extends CustomPainter {
  const Rim(this.radius);

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius((Offset.zero & size).deflate(.5), Radius.circular(radius - .5));
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Da.w13,
    );
    // Le reflet s'efface en descendant dans l'arrondi.
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, radius * .55), const [Da.w14, Color(0x00ffffff)]),
    );
  }

  @override
  bool shouldRepaint(Rim old) => old.radius != radius;
}

/// Verre : panneau à 65 %, flou du décor et liseré.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.radius, required this.child, this.lit = false, this.opacity = .65, this.blur = true});

  final double radius, opacity;
  final bool lit, blur;
  final Widget child;

  /// Le dessin de Windows refait chaque flou à part, à chaque image. Sur un
  /// petit bouton il ne se voit pas : on s'en passe.
  static final bool blurSmall = !Platform.isWindows;

  static final _filter = ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14, tileMode: TileMode.mirror);

  @override
  Widget build(BuildContext context) {
    final round = BorderRadius.circular(radius);
    final body = AnimatedContainer(
      duration: Da.fast,
      color: lit ? Da.w20 : Da.panel.withValues(alpha: opacity),
      child: CustomPaint(foregroundPainter: Rim(radius), child: child),
    );
    if (!blur) return ClipRRect(borderRadius: round, child: body);
    return ClipRRect(borderRadius: round, child: BackdropFilter.grouped(filter: _filter, child: body));
  }
}

/// Surface d'une carte ou d'une liste : panneau à 72 %, sans flou.
class Surface extends StatelessWidget {
  const Surface({super.key, required this.child, this.radius = 28, this.padding = EdgeInsets.zero, this.color});

  final double radius;
  final EdgeInsets padding;
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: ColoredBox(
          color: color ?? Da.panel.withValues(alpha: .72),
          child: CustomPaint(foregroundPainter: Rim(radius), child: Padding(padding: padding, child: child)),
        ),
      );
}

/// Bouton rond en verre, avec une icône.
class RoundButton extends StatelessWidget {
  const RoundButton(this.icon, {super.key, required this.label, required this.onTap, this.size = 42, this.selected, this.color, this.badge = false, this.on = false});

  final AppIcons icon;
  final String label;
  final VoidCallback? onTap;
  final double size;
  final bool? selected;
  final Color? color;

  /// Petit point d'accent : quelque chose attend.
  final bool badge;

  /// Réglage allumé, comme la lecture aléatoire : fond en dégradé.
  final bool on;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        tooltip: label,
        radius: size / 2,
        selected: on ? true : selected,
        builder: (_, lit) => SizedBox.square(
          dimension: size,
          child: Stack(children: [
            if (on)
              Container(
                alignment: Alignment.center,
                foregroundDecoration: BoxDecoration(color: lit ? const Color(0x1f000000) : null, shape: BoxShape.circle),
                decoration: const BoxDecoration(gradient: Da.go, shape: BoxShape.circle),
                child: AppIcon(icon, onGradient: true),
              )
            else
              Glass(radius: size / 2, lit: lit, blur: Glass.blurSmall, child: Center(child: Opacity(opacity: onTap == null ? .4 : 1, child: AppIcon(icon, color: color)))),
            if (badge)
              Positioned(
                top: 1,
                right: 1,
                child: Container(width: 11, height: 11, decoration: BoxDecoration(shape: BoxShape.circle, color: Da.accent, border: Border.all(color: Da.panel, width: 2))),
              ),
          ]),
        ),
      );
}

/// Bouton sans fond, pour l'intérieur d'une surface.
class PlainButton extends StatelessWidget {
  const PlainButton(this.icon, {super.key, required this.label, required this.onTap, this.size = 42, this.iconSize = 24, this.color, this.selected});

  final AppIcons icon;
  final String label;
  final VoidCallback? onTap;
  final double size, iconSize;
  final Color? color;
  final bool? selected;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        tooltip: label,
        radius: size / 2,
        selected: selected,
        builder: (_, lit) => AnimatedContainer(
          duration: Da.fast,
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: lit ? Da.w20 : const Color(0x00ffffff), borderRadius: BorderRadius.circular(size / 2)),
          child: Opacity(opacity: onTap == null ? .4 : 1, child: AppIcon(icon, size: iconSize, color: color)),
        ),
      );
}

enum ButtonKind { main, glass, danger, white }

/// Bouton avec un mot, et parfois une icône.
class WordButton extends StatelessWidget {
  const WordButton(this.text, {super.key, required this.onTap, this.icon, this.kind = ButtonKind.glass, this.height = 50, this.grow = true, this.busy = false, this.autofocus = false});

  final String text;
  final VoidCallback? onTap;
  final AppIcons? icon;
  final ButtonKind kind;
  final double height;

  /// Prend toute la largeur disponible.
  final bool grow;
  final bool busy, autofocus;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: busy ? null : onTap,
        radius: height / 2,
        autofocus: autofocus,
        builder: (_, lit) {
          final dark = kind == ButtonKind.main || kind == ButtonKind.white;
          final content = Opacity(
            opacity: onTap == null ? .5 : 1,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: grow ? 12 : 20),
              child: Row(
                mainAxisSize: grow ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy)
                    SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 3, color: dark ? Da.on : Da.ink))
                  else if (icon != null)
                    AppIcon(icon!, onGradient: dark),
                  if (icon != null || busy) const SizedBox(width: 9),
                  Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, style: Da.text.copyWith(color: dark ? Da.on : Da.ink)))),
                ],
              ),
            ),
          );
          if (kind == ButtonKind.glass) return SizedBox(height: height, child: Glass(radius: height / 2, lit: lit, blur: Glass.blurSmall, child: content));
          return AnimatedContainer(
            duration: Da.fast,
            height: height,
            foregroundDecoration: BoxDecoration(color: lit ? const Color(0x1f000000) : const Color(0x00000000), borderRadius: BorderRadius.circular(height / 2)),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(height / 2),
              gradient: kind == ButtonKind.main ? Da.go : null,
              color: switch (kind) { ButtonKind.danger => Da.danger, ButtonKind.white => Da.ink, _ => null },
            ),
            child: content,
          );
        },
      );
}

/// Choix qu'on allume ou qu'on éteint, comme « Aléatoire ».
class Choice extends StatelessWidget {
  const Choice(this.text, {super.key, required this.on, required this.onTap, this.icon, this.grow = false, this.height = 38});

  final String text;
  final bool on, grow;
  final VoidCallback? onTap;
  final AppIcons? icon;
  final double height;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        radius: height / 2,
        selected: on,
        builder: (_, lit) => AnimatedContainer(
          duration: Da.fast,
          height: height,
          padding: EdgeInsets.symmetric(horizontal: grow ? 6 : 16),
          alignment: grow ? Alignment.center : null,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(height / 2),
            gradient: on ? Da.go : null,
            color: on ? null : (lit ? Da.w20 : Da.panel.withValues(alpha: .65)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[AppIcon(icon!, size: 19, onGradient: on), const SizedBox(width: 7)],
              Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: on ? Da.on : Da.ink))),
            ],
          ),
        ),
      );
}

/// Barre d'onglets.
class Tabs extends StatelessWidget {
  const Tabs(this.names, {super.key, required this.index, required this.onPick});

  final List<String> names;
  final int index;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 42,
        child: Glass(
          radius: 21,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                for (final (i, name) in names.indexed) ...[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(
                    child: Tap(
                      onTap: () => onPick(i),
                      radius: 17,
                      selected: i == index,
                      builder: (_, lit) => AnimatedContainer(
                        duration: Da.fast,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(17), gradient: i == index ? Da.go : null, color: i == index ? null : (lit ? Da.w10 : const Color(0x00ffffff))),
                        child: Text(name, maxLines: 1, style: Da.bold.copyWith(color: i == index ? Da.on : Da.w68)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
}

/// Interrupteur.
class Toggle extends StatelessWidget {
  const Toggle({super.key, required this.on, required this.onChanged, required this.label});

  final bool on;
  final ValueChanged<bool>? onChanged;
  final String label;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          toggled: on,
          child: Tap(
            onTap: onChanged == null ? null : () => onChanged!(!on),
            label: label,
            radius: 14,
            builder: (_, lit) => AnimatedContainer(
              duration: Da.fast,
              width: 48,
              height: 28,
              padding: const EdgeInsets.all(4),
              alignment: on ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: on ? Da.accent : Da.w20),
              child: Container(width: 20, height: 20, decoration: BoxDecoration(shape: BoxShape.circle, color: on ? Da.on : Da.ink)),
            ),
          ),
        ),
      );
}

/// Champ de saisie.
class InputField extends StatefulWidget {
  const InputField({
    super.key,
    this.controller,
    this.hint,
    this.label,
    this.icon,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.focus,
    this.keyboard,
    this.lines = 1,
    this.clearable = false,
    this.obscure = false,
  });

  final TextEditingController? controller;
  final String? hint, label;
  final AppIcons? icon;
  final ValueChanged<String>? onChanged, onSubmitted;
  final bool autofocus, clearable, obscure;
  final FocusNode? focus;
  final TextInputType? keyboard;
  final int lines;

  @override
  State<InputField> createState() => _InputFieldState();
}

class _InputFieldState extends State<InputField> {
  late final TextEditingController _text = widget.controller ?? TextEditingController();
  late final FocusNode _focus = widget.focus ?? FocusNode();

  @override
  void dispose() {
    if (widget.controller == null) _text.dispose();
    if (widget.focus == null) _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_focus, _text]),
        builder: (context, _) => CustomPaint(
          foregroundPainter: _focus.hasFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional ? const _FocusRing(16) : null,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            decoration: BoxDecoration(color: _focus.hasFocus ? Da.w14 : Da.w10, borderRadius: BorderRadius.circular(16)),
            child: Row(
              crossAxisAlignment: widget.lines > 1 ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              children: [
                SizedBox(width: widget.icon == null ? 16 : 14),
                if (widget.icon != null) ...[AppIcon(widget.icon!), const SizedBox(width: 10)],
                Expanded(
                  child: Semantics(
                    label: widget.label ?? widget.hint,
                    child: TextField(
                      controller: _text,
                      focusNode: _focus,
                      autofocus: widget.autofocus,
                      obscureText: widget.obscure,
                      keyboardType: widget.keyboard,
                      minLines: widget.lines > 1 ? 4 : 1,
                      maxLines: widget.lines,
                      onChanged: widget.onChanged,
                      onSubmitted: widget.onSubmitted,
                      style: Da.text,
                      cursorColor: Da.accent,
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 12),
                        hintText: widget.hint,
                        hintStyle: Da.text.copyWith(color: Da.w76),
                      ),
                    ),
                  ),
                ),
                if (widget.clearable && _text.text.isNotEmpty)
                  PlainButton(AppIcons.close, label: 'Effacer', iconSize: 17, size: 40, onTap: () {
                    _text.clear();
                    widget.onChanged?.call('');
                  })
                else
                  const SizedBox(width: 16),
              ],
            ),
          ),
        ),
      );
}

/// Curseur : rail de 8, bille de 24. L'effet n'est appliqué qu'au relâcher,
/// sauf avec [live].
class SeekBar extends StatefulWidget {
  const SeekBar({super.key, required this.value, required this.onChanged, this.onPreview, required this.label, this.live = false, this.slim = false, this.format});

  /// Entre 0 et 1.
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double?>? onPreview;
  final String label;
  final bool live, slim;
  final String Function(double)? format;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _drag;
  bool _hover = false, _focus = false;

  double get _value => (_drag ?? widget.value).clamp(0, 1).toDouble();

  void _to(double x, double width) {
    final v = ((x - 12) / (width - 24)).clamp(0.0, 1.0);
    setState(() => _drag = v);
    widget.onPreview?.call(v);
    if (widget.live) widget.onChanged?.call(v);
  }

  void _drop() {
    final v = _drag;
    if (v != null && !widget.live) widget.onChanged?.call(v);
    widget.onPreview?.call(null);
    setState(() => _drag = null);
  }

  void _step(double by) => widget.onChanged?.call((widget.value + by).clamp(0, 1).toDouble());

  @override
  Widget build(BuildContext context) {
    final on = widget.onChanged != null;
    String say(double v) => widget.format?.call(v.clamp(0, 1).toDouble()) ?? '${(v.clamp(0, 1) * 100).round()} %';
    return Semantics(
      slider: true,
      label: widget.label,
      value: say(_value),
      increasedValue: on ? say(_value + .05) : null,
      decreasedValue: on ? say(_value - .05) : null,
      onIncrease: on ? () => _step(.05) : null,
      onDecrease: on ? () => _step(-.05) : null,
      child: FocusableActionDetector(
        enabled: on,
        mouseCursor: on ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowRight): _StepIntent(.02),
          SingleActivator(LogicalKeyboardKey.arrowLeft): _StepIntent(-.02),
        },
        actions: {_StepIntent: CallbackAction<_StepIntent>(onInvoke: (i) => _step(i.by))},
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: on ? (d) => _to(d.localPosition.dx, box.maxWidth) : null,
            onTapUp: on ? (_) => _drop() : null,
            onTapCancel: on ? () {} : null,
            onHorizontalDragStart: on ? (d) => _to(d.localPosition.dx, box.maxWidth) : null,
            onHorizontalDragUpdate: on ? (d) => _to(d.localPosition.dx, box.maxWidth) : null,
            onHorizontalDragEnd: on ? (_) => _drop() : null,
            onHorizontalDragCancel: on ? () => setState(() => _drag = null) : null,
            child: SizedBox(
              height: 24,
              width: double.infinity,
              child: CustomPaint(painter: _BarPainter(_value, !widget.slim || _hover || _drag != null || _focus, _focus)),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepIntent extends Intent {
  const _StepIntent(this.by);
  final double by;
}

class _BarPainter extends CustomPainter {
  const _BarPainter(this.value, this.ball, this.focus);

  final double value;
  final bool ball, focus;

  @override
  void paint(Canvas canvas, Size size) {
    final track = RRect.fromRectAndRadius(Rect.fromLTWH(0, 8, size.width, 8), const Radius.circular(4));
    canvas.drawRRect(track, Paint()..color = Da.w20);
    final x = 12 + (size.width - 24) * value;
    canvas
      ..save()
      ..clipRRect(track)
      ..drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 8, ball ? x : size.width * value, 8), const Radius.circular(4)), Paint()..color = Da.accent)
      ..restore();
    if (!ball) return;
    final center = Offset(x, 12);
    if (focus) {
      canvas.drawCircle(center, 18, Paint()..color = Da.accent);
      canvas.drawCircle(center, 15, Paint()..color = Da.panel);
    }
    canvas.drawCircle(center, 12, Paint()..color = Da.ink);
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.value != value || old.ball != ball || old.focus != focus;
}

/// Message bref en bas d'écran, avec parfois un bouton pour annuler.
abstract final class Toast {
  static OverlayEntry? _entry;
  static Timer? _timer;

  static void show(BuildContext context, String text, {String? action, VoidCallback? onAction}) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    hide();
    final wide = Da.isWide(context);
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: 14,
        right: 14,
        bottom: (wide ? 112 : 90) + MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom,
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 160),
            curve: Da.curve,
            builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 12 * (1 - v)), child: child)),
            child: Semantics(
              liveRegion: true,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 460),
                padding: EdgeInsets.fromLTRB(18, 0, action == null ? 18 : 6, 0),
                decoration: BoxDecoration(color: Da.ink, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 24, offset: Offset(0, 6))]),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Padding(padding: const EdgeInsets.symmetric(vertical: 13), child: Text(text, style: Da.text.copyWith(color: Da.on, height: 1.4)))),
                    if (action != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Tap(
                          onTap: () {
                            hide();
                            onAction?.call();
                          },
                          radius: 18,
                          builder: (_, lit) => Container(
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: lit ? const Color(0xff2c3a45) : Da.panel, borderRadius: BorderRadius.circular(18)),
                            child: Text(action, style: Da.text),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    _timer = Timer(Duration(seconds: action == null ? 3 : 6), hide);
  }

  static void hide() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry = null;
  }
}

/// Fond les bords d'une liste, seulement du côté où elle continue.
class SoftEdges extends StatefulWidget {
  const SoftEdges({super.key, required this.child});

  final Widget child;

  @override
  State<SoftEdges> createState() => _SoftEdgesState();
}

class _SoftEdgesState extends State<SoftEdges> {
  static const _size = 22.0;
  double _top = 0, _bottom = 0;

  bool _read(ScrollMetrics m, int depth) {
    if (depth != 0 || m.axis != Axis.vertical || !m.hasContentDimensions) return false;
    final top = m.extentBefore.clamp(0.0, _size), bottom = m.extentAfter.clamp(0.0, _size);
    if (top != _top || bottom != _bottom) {
      setState(() {
        _top = top;
        _bottom = bottom;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _read(n.metrics, n.depth),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _read(n.metrics, n.depth),
          child: _EdgeMask(top: _top, bottom: _bottom, child: widget.child),
        ),
      );
}

class _EdgeMask extends SingleChildRenderObjectWidget {
  const _EdgeMask({required this.top, required this.bottom, super.child});

  final double top, bottom;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderEdges(top, bottom);

  @override
  void updateRenderObject(BuildContext context, _RenderEdges box) => box.set(top, bottom);
}

/// Un calque de plus seulement quand il y a quelque chose à fondre.
class _RenderEdges extends RenderProxyBox {
  _RenderEdges(this._top, this._bottom);

  double _top, _bottom;

  void set(double top, double bottom) {
    if (top == _top && bottom == _bottom) return;
    final before = alwaysNeedsCompositing;
    _top = top;
    _bottom = bottom;
    if (alwaysNeedsCompositing != before) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _top + _bottom > 0;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!alwaysNeedsCompositing || size.height <= _top + _bottom) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    const none = Color(0x00000000), full = Color(0xff000000);
    final h = size.height;
    final mask = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, h),
        [if (_top > 0) none, full, full, if (_bottom > 0) none],
        [if (_top > 0) 0, _top / h, 1 - _bottom / h, if (_bottom > 0) 1],
      )
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    layer = mask;
    context.pushLayer(mask, super.paint, offset);
  }
}
