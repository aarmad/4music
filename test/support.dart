/// Outils partagés par les essais.
library;

import 'dart:async';

import 'package:fourmusic/player/engine.dart';

/// Moteur muet, piloté par les tests.
class FakeEngine implements AudioEngine {
  final _playing = StreamController<bool>.broadcast(sync: true);
  final _states = StreamController<EngineState>.broadcast(sync: true);
  final _advanced = StreamController<int>.broadcast(sync: true);
  final _positions = StreamController<Duration>.broadcast(sync: true);
  final _errors = StreamController<String>.broadcast(sync: true);

  Sound? now, next;
  double volume = 1;
  int opened = 0;
  @override
  bool playing = false;
  @override
  EngineState state = EngineState.idle;
  @override
  Duration position = Duration.zero;
  @override
  Duration? duration;
  @override
  Stream<int> get advanced => _advanced.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<bool> get playingChanges => _playing.stream;
  @override
  Stream<Duration> get positions => _positions.stream;
  @override
  Stream<EngineState> get states => _states.stream;

  void _set(EngineState s) {
    state = s;
    _states.add(s);
  }

  @override
  Future<void> open(Sound now, Sound? next, {Duration at = Duration.zero, required bool play}) async {
    opened++;
    this.now = now;
    this.next = next;
    position = at;
    _set(EngineState.ready);
    if (play) await this.play();
  }

  @override
  Future<void> setNext(Sound? next) async => this.next = next;
  @override
  Future<void> play() async => _playing.add(playing = true);
  @override
  Future<void> pause() async => _playing.add(playing = false);
  @override
  Future<void> seek(Duration to) async {
    position = to;
    if (state == EngineState.ended) _set(EngineState.ready);
  }

  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> stop() async {
    playing = false;
    now = next = null;
    _set(EngineState.idle);
  }

  @override
  Future<void> dispose() async {}

  /// Fait avancer la lecture de [d], seconde par seconde.
  void run(Duration d) {
    for (var i = 0; i < d.inSeconds; i++) {
      _positions.add(position += const Duration(seconds: 1));
    }
  }

  /// Fin du morceau en cours : enchaîne, ou s'arrête s'il n'y a rien après.
  void finish() {
    if (next == null) {
      _set(EngineState.ended);
      return;
    }
    now = next;
    next = null;
    position = Duration.zero;
    _advanced.add(now!.key);
  }

  void fail() => _errors.add('illisible');
}
