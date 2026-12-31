/// Rangée de tuiles : la choisie est grande, les suivantes plus petites.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'basics.dart';
import 'da.dart';

/// Ce qu'une tuile montre.
class Tile {
  const Tile({required this.id, required this.name, required this.image, required this.onOpen, this.onMenu});

  final String id, name;

  /// Image de la tuile, pour une taille donnée.
  final Widget Function(double size) image;
  final VoidCallback onOpen;
  final void Function(Offset? at)? onMenu;
}

class Carousel extends StatefulWidget {
  const Carousel({super.key, required this.tiles, required this.index, required this.onIndex, required this.tall, this.left = 20});

  final List<Tile> tiles;
  final int index;
  final ValueChanged<int> onIndex;

  /// Taille de la tuile choisie.
  final double tall, left;

  @override
  State<Carousel> createState() => _CarouselState();
}

class _CarouselState extends State<Carousel> with SingleTickerProviderStateMixin {
  late final AnimationController _at = AnimationController.unbounded(vsync: this, value: widget.index.toDouble());
  bool _dragging = false;
  double _wheel = 0;

  double get _step => widget.tall * .8 + 18;
  int get _last => math.max(0, widget.tiles.length - 1);

  @override
  void didUpdateWidget(Carousel old) {
    super.didUpdateWidget(old);
    if (_dragging) return;
    final jump = (widget.index - _at.value).abs() > 12 || MediaQuery.disableAnimationsOf(context);
    if (jump) {
      _at.value = widget.index.toDouble();
    } else if (old.index != widget.index) {
      _at.animateTo(widget.index.toDouble(), duration: Da.move, curve: Da.curve);
    }
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  void _pick(int i) {
    final to = i.clamp(0, _last);
    if (to != widget.index) {
      widget.onIndex(to);
    } else {
      _at.animateTo(to.toDouble(), duration: Da.move, curve: Da.curve);
    }
  }

  void _drop(DragEndDetails d) {
    _dragging = false;
    // L'élan compte : un geste vif saute plusieurs tuiles.
    final far = _at.value - (d.primaryVelocity ?? 0) / _step * .18;
    final to = far.round().clamp(0, _last);
    _at.animateTo(to.toDouble(), duration: Da.move * (1 + math.min(2, (to - _at.value).abs() / 4)), curve: Da.curve);
    if (to != widget.index) widget.onIndex(to);
  }

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowRight): _MoveIntent(1),
          SingleActivator(LogicalKeyboardKey.arrowLeft): _MoveIntent(-1),
        },
        actions: {_MoveIntent: CallbackAction<_MoveIntent>(onInvoke: (i) => _pick(widget.index + i.by))},
        child: Listener(
          onPointerSignal: (e) {
            if (e is! PointerScrollEvent) return;
            // La molette avance d'une tuile par cran, le pavé tactile suit le doigt.
            _wheel += e.scrollDelta.dx.abs() > e.scrollDelta.dy.abs() ? e.scrollDelta.dx : e.scrollDelta.dy;
            if (_wheel.abs() < 50) return;
            _pick(widget.index + _wheel.sign.toInt());
            _wheel = 0;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (_) {
              _dragging = true;
              _at.stop();
            },
            onHorizontalDragUpdate: (d) {
              var by = -d.primaryDelta! / _step;
              // Résistance au bout de la rangée.
              if ((_at.value < 0 && by < 0) || (_at.value > _last && by > 0)) by *= .25;
              _at.value += by;
            },
            onHorizontalDragEnd: _drop,
            onHorizontalDragCancel: () => _drop(DragEndDetails(primaryVelocity: 0)),
            child: LayoutBuilder(
              builder: (context, box) => AnimatedBuilder(
                animation: _at,
                builder: (context, _) {
                  final first = math.max(0, _at.value.floor() - 1);
                  final last = math.min(_last, (_at.value + (box.maxWidth - widget.left) / _step).ceil() + 1);
                  final order = [for (var i = first; i <= last; i++) i]
                    ..sort((a, b) => (b - _at.value).abs().compareTo((a - _at.value).abs()));
                  return Stack(clipBehavior: Clip.none, children: [
                    for (final i in order)
                      if (i < widget.tiles.length) _tile(i),
                  ]);
                },
              ),
            ),
          ),
        ),
      );

  Widget _tile(int i) {
    final tile = widget.tiles[i], tall = widget.tall;
    final d = i - _at.value, near = d.clamp(0.0, 1.0), side = d.clamp(-1.0, 1.0);
    final chosen = 1 - d.abs().clamp(0.0, 1.0);
    final x = d * _step + near * tall * .2 + side * 6, scale = .8 + .2 * chosen;
    return Positioned(
      key: ValueKey(tile.id),
      top: tall * .14,
      left: widget.left,
      width: tall,
      height: tall,
      child: Transform(
        alignment: Alignment.bottomLeft,
        transform: Matrix4.translationValues(x, 0, 0)..scaleByDouble(scale, scale, 1, 1),
        child: Tap(
          onTap: () => i == widget.index ? tile.onOpen() : _pick(i),
          onLongPress: tile.onMenu == null ? null : () => tile.onMenu!(null),
          onMenu: tile.onMenu,
          label: tile.name,
          selected: i == widget.index,
          radius: tall * .225,
          builder: (context, lit) => Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Transform.translate(
                offset: Offset(0, -9 * chosen),
                child: Transform.scale(
                  scale: 1 + .04 * chosen + (lit && chosen < .5 ? .02 : 0),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(tall * .225),
                      boxShadow: chosen > .02
                          ? [BoxShadow(color: Color.fromRGBO(0, 0, 0, .55 * chosen), blurRadius: 26, spreadRadius: -6, offset: const Offset(0, 18))]
                          : null,
                    ),
                    child: tile.image(tall),
                  ),
                ),
              ),
              if (chosen > .5)
                Positioned(
                  bottom: -12,
                  child: Opacity(
                    opacity: (chosen - .5) * 2,
                    child: Container(
                      constraints: BoxConstraints(maxWidth: tall + 24),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                      decoration: BoxDecoration(
                        color: Da.accent,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 8, offset: Offset(0, 2))],
                      ),
                      child: Text(tile.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.on, height: 1.4)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MoveIntent extends Intent {
  const _MoveIntent(this.by);

  final int by;
}
