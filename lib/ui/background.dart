/// Décor de l'appli : le dégradé et ses trois vagues qui glissent.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'da.dart';
import 'icons.dart';

/// Battement commun à ce qui bouge sans arrêt : les vagues et les barres du
/// morceau en cours. Elles avancent ensemble, trente fois par seconde au plus :
/// c'est assez pour des mouvements aussi lents, et ça ménage la batterie. Plus
/// rien ne bat quand l'appli n'est pas visible.
class Beat extends ChangeNotifier with WidgetsBindingObserver {
  Beat._();

  static final Beat it = Beat._();

  final Stopwatch _clock = Stopwatch();
  Timer? _timer;
  int _period = 0;

  double get seconds => _clock.elapsedMicroseconds / 1e6;

  /// Sur ordinateur : la fenêtre se voit encore, mais on travaille ailleurs.
  static bool get aside => Platform.isWindows && WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive;

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) WidgetsBinding.instance.addObserver(this);
    super.addListener(listener);
    _sync();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) WidgetsBinding.instance.removeObserver(this);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void _sync() {
    final state = WidgetsBinding.instance.lifecycleState;
    final shown = state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    final period = !shown || !hasListeners ? 0 : (aside ? 125 : 33);
    if (period == _period) return;
    _period = period;
    _timer?.cancel();
    _timer = period == 0 ? null : Timer.periodic(Duration(milliseconds: period), (_) => notifyListeners());
    period == 0 ? _clock.stop() : _clock.start();
  }
}

/// Les trois vagues. Elles se figent quand on ne regarde plus l'appli.
class Waves extends StatefulWidget {
  const Waves({super.key, this.still = false});

  final bool still;

  @override
  State<Waves> createState() => _WavesState();
}

class _WavesState extends State<Waves> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => setState(() {});

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = !widget.still && !Beat.aside && TickerMode.valuesOf(context).enabled && !MediaQuery.disableAnimationsOf(context);
    return RepaintBoundary(child: CustomPaint(painter: _WavePainter(run), size: Size.infinite));
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(bool run) : super(repaint: run ? Beat.it : null);

  static final Path _wave = parsePath('M0 40C200 0 400 0 600 40S1000 80 1200 40V200H0z');
  static const _period = 1200.0;

  // Départ (part de la hauteur), décalage, durée d'une longueur d'onde, sens.
  static const _layers = [(.38, 0.0, 34.0, -1), (.54, 420.0, 23.0, 1), (.70, 800.0, 15.0, -1)];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..shader = Da.sea.createShader(Offset.zero & size));
    final paint = Paint()..color = const Color(0x12ffffff);
    canvas.clipRect(Offset.zero & size);
    for (final (top, shift, seconds, way) in _layers) {
      final y = size.height * top, height = size.height - y;
      var x = (shift + way * _period * (Beat.it.seconds / seconds)) % _period;
      x -= _period;
      canvas
        ..save()
        ..translate(x, y)
        ..scale(1, height / 200);
      for (; x < size.width; x += _period) {
        canvas
          ..drawPath(_wave, paint)
          ..translate(_period, 0);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => false;
}

/// Page de l'appli, posée sur le décor. Les verres d'une même page partagent
/// un seul flou.
class Sea extends StatelessWidget {
  const Sea({super.key, required this.child, this.still = false});

  final Widget child;
  final bool still;

  @override
  Widget build(BuildContext context) => BackdropGroup(
        child: Stack(fit: StackFit.expand, children: [Waves(still: still), child]),
      );
}
