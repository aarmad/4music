/// Décor de l'appli : le dégradé et ses trois vagues qui glissent.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'da.dart';
import 'icons.dart';

/// Heure des vagues, commune à tout l'écran. Elle s'arrête dès que l'appli
/// n'est plus visible, et n'avance que trente fois par seconde : c'est assez
/// pour un mouvement aussi lent, et ça ménage la batterie.
class Waves extends StatefulWidget {
  const Waves({super.key, this.still = false});

  final bool still;

  @override
  State<Waves> createState() => _WavesState();
}

class _WavesState extends State<Waves> with WidgetsBindingObserver {
  final ValueNotifier<double> _time = ValueNotifier(0);
  final Stopwatch _clock = Stopwatch();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Waves old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void _sync() {
    final state = WidgetsBinding.instance.lifecycleState;
    final shown = state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    final run = shown && !widget.still && TickerMode.valuesOf(context).enabled && !MediaQuery.disableAnimationsOf(context);
    if (run == (_timer != null)) return;
    if (run) {
      _clock.start();
      _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => _time.value = _clock.elapsedMicroseconds / 1e6);
    } else {
      _clock.stop();
      _timer!.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: CustomPaint(painter: _WavePainter(_time), size: Size.infinite));
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.time) : super(repaint: time);

  final ValueNotifier<double> time;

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
      var x = (shift + way * _period * (time.value / seconds)) % _period;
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
