/// Moteur audio, caché derrière une interface pour pouvoir en changer.
library;

import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// Un fichier à jouer. [key] est la place correspondante dans la file.
class Sound {
  const Sound(this.key, this.path);

  final int key;
  final String path;
}

enum EngineState { idle, loading, ready, ended }

abstract interface class AudioEngine {
  bool get playing;
  Stream<bool> get playingChanges;
  EngineState get state;
  Stream<EngineState> get states;

  /// Le moteur est passé tout seul au morceau suivant, dont voici la clé.
  Stream<int> get advanced;
  Stream<Duration> get positions;
  Duration get position;

  /// Durée exacte, une fois le fichier ouvert.
  Duration? get duration;
  Stream<String> get errors;

  Future<void> open(Sound now, Sound? next, {Duration at = Duration.zero, required bool play});

  /// Prépare le morceau suivant, pour enchaîner sans blanc.
  Future<void> setNext(Sound? next);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Future<void> setVolume(double volume);
  Future<void> stop();
  Future<void> dispose();
}

/// just_audio : ExoPlayer sur Android, le lecteur du système sur Windows.
///
/// La liste donnée au lecteur ne fait que s'allonger : en cours, suivant, puis
/// le suivant d'après… Rien n'est retiré avant le morceau en cours, ce qui
/// évite tout décalage de numéro au moment d'un enchaînement.
class JustAudioEngine implements AudioEngine {
  JustAudioEngine() {
    if (Platform.isAndroid) {
      unawaited(AudioSession.instance.then((s) => s.configure(const AudioSessionConfiguration.music())));
    }
    _subs = [
      _player.currentIndexStream.listen(_onIndex),
      _player.playbackEventStream.listen(_onEvent, onError: (Object e) => _errors.add('$e')),
      _player.errorStream.listen((e) => _errors.add(e.message ?? 'erreur ${e.code}')),
      _player.playingStream.listen((p) {
        _playing.add(p);
        if (!p) _checkEnd();
      }),
    ];
  }

  final AudioPlayer _player = AudioPlayer();
  late final List<StreamSubscription<Object?>> _subs;
  final _states = StreamController<EngineState>.broadcast();
  final _advanced = StreamController<int>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _playing = StreamController<bool>.broadcast();

  /// Clés des morceaux donnés au lecteur, dans l'ordre.
  final List<int> _keys = [];
  int _at = 0;
  EngineState _state = EngineState.idle;
  bool _opening = false;

  /// Les changements de liste passent un par un.
  Future<void> _turn = Future.value();

  Future<void> _queued(Future<void> Function() job) {
    final done = _turn.then((_) => job());
    return _turn = done.catchError((Object e) {
      debugPrint('Lecteur : $e');
    });
  }

  @override
  bool get playing => _player.playing;
  @override
  Stream<bool> get playingChanges => _playing.stream.distinct();
  @override
  EngineState get state => _state;
  @override
  Stream<EngineState> get states => _states.stream;
  @override
  Stream<int> get advanced => _advanced.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Duration get position => _player.position;
  @override
  Duration? get duration => _player.duration;
  @override
  late final Stream<Duration> positions = _player.createPositionStream(
    steps: 1200,
    minPeriod: const Duration(milliseconds: 100),
    maxPeriod: const Duration(milliseconds: 200),
  );

  void _onIndex(int? index) {
    if (index == null || _opening || index <= _at || index >= _keys.length) return;
    _at = index;
    _advanced.add(_keys[index]);
  }

  void _onEvent(PlaybackEvent e) {
    if (_opening) return;
    _set(switch (e.processingState) {
      ProcessingState.idle => EngineState.idle,
      ProcessingState.loading || ProcessingState.buffering => EngineState.loading,
      ProcessingState.ready => EngineState.ready,
      ProcessingState.completed => EngineState.ended,
    });
  }

  /// Sur Windows, la fin du dernier morceau n'est parfois signalée que par un
  /// arrêt à la toute fin.
  void _checkEnd() {
    final total = _player.duration;
    if (!Platform.isWindows || total == null || _at < _keys.length - 1) return;
    if (total > Duration.zero && total - _player.position < const Duration(milliseconds: 250)) _set(EngineState.ended);
  }

  void _set(EngineState s) {
    if (s == _state) return;
    _state = s;
    _states.add(s);
  }

  AudioSource _source(Sound s) => AudioSource.file(s.path);

  @override
  Future<void> open(Sound now, Sound? next, {Duration at = Duration.zero, required bool play}) {
    _opening = true;
    _set(EngineState.loading);
    return _queued(() async {
      _opening = true;
      _keys
        ..clear()
        ..add(now.key);
      if (next != null) _keys.add(next.key);
      _at = 0;
      try {
        await _player.setAudioSources(
          [_source(now), if (next != null) _source(next)],
          initialIndex: 0,
          initialPosition: at,
        );
        _opening = false;
        _set(EngineState.ready);
        // `play` ne se termine qu'à la fin de la lecture : on ne l'attend pas.
        if (play) unawaited(_player.play());
      } on PlayerInterruptedException {
        // Un autre morceau a été demandé entre-temps.
      } on Object catch (e) {
        _opening = false;
        _errors.add('$e');
      } finally {
        _opening = false;
      }
    });
  }

  @override
  Future<void> setNext(Sound? next) => _queued(() async {
        final index = _player.currentIndex ?? _at;
        if (_keys.length > index + 1) {
          await _player.removeAudioSourceRange(index + 1, _keys.length);
          _keys.removeRange(index + 1, _keys.length);
        }
        if (next != null) {
          _keys.add(next.key);
          await _player.addAudioSource(_source(next));
        }
      });

  @override
  Future<void> play() async => unawaited(_player.play());

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration to) async {
    await _player.seek(to);
    if (_state == EngineState.ended) _set(EngineState.ready);
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume.clamp(0, 1).toDouble());

  @override
  Future<void> stop() => _queued(() async {
        _keys.clear();
        _at = 0;
        await _player.stop();
        await _player.clearAudioSources();
        _set(EngineState.idle);
      });

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _player.dispose();
  }
}
