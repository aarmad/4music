/// Fondu enchaîné : la fin d'un morceau se mêle au début du suivant.
library;

import 'dart:async';
import 'dart:math' as math;

import 'engine.dart';

/// Deux lecteurs qui se relaient. Sans fondu, le premier sert seul et enchaîne
/// lui-même sans blanc ; le second n'est créé qu'au premier fondu.
class FadeEngine implements AudioEngine {
  FadeEngine(this._make, this._wish) {
    _now = _start();
  }

  final AudioEngine Function() _make;

  /// Durée voulue. Zéro : pas de fondu.
  final Duration Function() _wish;

  /// Lecteur qu'on entend et que l'appli affiche, et lecteur en réserve.
  late AudioEngine _now;
  AudioEngine? _other;

  final _subs = <StreamSubscription<Object?>>[];
  final _playing = StreamController<bool>.broadcast();
  final _states = StreamController<EngineState>.broadcast();
  final _advanced = StreamController<int>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final _errors = StreamController<String>.broadcast();

  /// Morceau en cours, morceau suivant, et celui que le lecteur connaît déjà.
  Sound? _current, _next, _handed;
  bool _handing = false;

  /// Morceau demandé au lecteur en réserve, et s'il a fini de l'ouvrir.
  Sound? _asked;
  bool _opened = false;

  /// S'il ne s'ouvre pas, le morceau en cours ira simplement à sa fin.
  bool get _ready => _opened && _other?.state == EngineState.ready;

  double _volume = 1, _leaving = 1;
  Timer? _ramp;
  Duration _done = Duration.zero;

  static const _tick = Duration(milliseconds: 40), _early = Duration(seconds: 4);

  AudioEngine _start() {
    final e = _make();
    bool mine() => identical(e, _now);
    _subs.addAll([
      e.playingChanges.listen((on) {
        if (!mine()) return;
        // Un appel téléphonique a coupé le son en plein fondu.
        if (!on) _finish();
        _playing.add(on);
      }),
      e.states.listen((s) {
        if (mine()) _states.add(s);
      }),
      e.advanced.listen((key) {
        if (!mine()) return;
        _current = [_handed, _next].where((s) => s?.key == key).firstOrNull;
        _advanced.add(key);
      }),
      e.errors.listen((m) {
        if (mine()) _errors.add(m);
      }),
      e.positions.listen((p) {
        if (mine()) _onPosition(p);
      }),
    ]);
    return e;
  }

  @override
  bool get playing => _now.playing;
  @override
  Stream<bool> get playingChanges => _playing.stream.distinct();
  @override
  EngineState get state => _now.state;
  @override
  Stream<EngineState> get states => _states.stream;
  @override
  Stream<int> get advanced => _advanced.stream;
  @override
  Stream<Duration> get positions => _positions.stream;
  @override
  Duration get position => _now.position;
  @override
  Duration? get duration => _now.duration;
  @override
  Stream<String> get errors => _errors.stream;

  bool get _fades => _wish() > Duration.zero;

  void _onPosition(Duration at) {
    _positions.add(at);
    // Le réglage a pu changer en cours de morceau.
    if (!identical(_handed, _fades ? null : _next)) unawaited(_hand());
    final next = _next, total = _now.duration ?? _current?.length;
    if (next == null || !_fades || total == null || !_now.playing || _ramp != null || _handing) return;
    // Un morceau très court garde l'essentiel pour lui.
    final wish = _wish(), fade = wish < total ~/ 3 ? wish : total ~/ 3, left = total - at;
    if (left <= fade + _early) _prepare(next);
    if (left <= fade && left > const Duration(milliseconds: 400) && _ready) _cross(left);
  }

  /// Sans fondu, le lecteur connaît le morceau suivant et enchaîne tout seul.
  /// Avec un fondu, il doit l'ignorer.
  Future<void> _hand() async {
    if (_handing) return;
    _handing = true;
    try {
      _handed = _fades ? null : _next;
      await _now.setNext(_handed);
    } finally {
      _handing = false;
    }
  }

  void _prepare(Sound next) {
    if (_asked?.key == next.key) return;
    _asked = next;
    _opened = false;
    final other = _other ??= _start();
    unawaited(other.setVolume(0));
    unawaited(other.open(next, null, play: false).then((_) {
      if (identical(_asked, next)) _opened = true;
    }));
  }

  void _forget() {
    if (_asked == null) return;
    _asked = null;
    _opened = false;
    unawaited(_other!.stop());
  }

  void _cross(Duration time) {
    final fresh = _other!, key = _next!.key;
    _current = _next;
    _other = _now;
    _now = fresh;
    _next = _handed = _asked = null;
    _opened = false;
    _leaving = _volume;
    _done = Duration.zero;
    unawaited(fresh.play());
    _advanced.add(key);
    _ramp = Timer.periodic(_tick, (_) {
      _done += _tick;
      if (_done >= time) return _finish();
      // Puissance constante : ni creux ni bosse au milieu.
      final turn = _done.inMicroseconds / time.inMicroseconds * math.pi / 2;
      unawaited(_now.setVolume(_volume * math.sin(turn)));
      unawaited(_other!.setVolume(_leaving * math.cos(turn)));
    });
  }

  /// Termine un fondu tout de suite : seul le nouveau morceau reste.
  void _finish() {
    if (_ramp == null) return;
    _ramp!.cancel();
    _ramp = null;
    unawaited(_other!.stop());
    unawaited(_now.setVolume(_volume));
  }

  @override
  Future<void> open(Sound now, Sound? next, {Duration at = Duration.zero, required bool play}) {
    _finish();
    _forget();
    _current = now;
    _next = next;
    _handed = _fades ? null : next;
    return _now.open(now, _handed, at: at, play: play);
  }

  @override
  Future<void> setNext(Sound? next) async {
    _next = next;
    if (_asked != null && _asked!.key != next?.key) _forget();
    if (!identical(_handed, _fades ? null : next)) await _hand();
  }

  @override
  Future<void> play() => _now.play();

  @override
  Future<void> pause() {
    _finish();
    return _now.pause();
  }

  @override
  Future<void> seek(Duration to) {
    _finish();
    return _now.seek(to);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    if (_ramp == null) await _now.setVolume(volume);
  }

  @override
  Future<void> stop() {
    _finish();
    _forget();
    _current = _next = _handed = null;
    return _now.stop();
  }

  @override
  Future<void> dispose() async {
    _ramp?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _now.dispose();
    await _other?.dispose();
  }
}
