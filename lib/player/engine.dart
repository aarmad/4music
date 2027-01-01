/// Moteur audio, caché derrière une interface pour pouvoir en changer.
library;

import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// Un fichier à jouer. [key] est la place correspondante dans la file.
class Sound {
  const Sound(this.key, this.path, {this.length});

  final int key;
  final String path;

  /// Durée lue dans le fichier.
  final Duration? length;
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

/// just_audio : ExoPlayer sur Android. Sur Windows, le lecteur du système, que
/// l'appli branche elle-même (`windows/runner/audio_host.cpp`).
///
/// La liste donnée au lecteur ne fait que s'allonger : en cours, suivant, puis
/// le suivant d'après… Rien n'est retiré avant le morceau en cours, ce qui
/// évite tout décalage de numéro au moment d'un enchaînement.
class JustAudioEngine implements AudioEngine {
  /// [onSound] reçoit le numéro de la piste audio d'Android, que les égaliseurs
  /// du téléphone demandent.
  JustAudioEngine({void Function(int id)? onSound}) : _onSound = onSound {
    if (Platform.isAndroid) {
      unawaited(AudioSession.instance.then((s) => s.configure(const AudioSessionConfiguration.music())));
    }
    _subs = [
      _player.currentIndexStream.listen(_onIndex),
      _player.playbackEventStream.listen(_onEvent, onError: (Object e) => _errors.add('$e')),
      _player.errorStream.listen((e) => _errors.add(e.message ?? 'erreur ${e.code}')),
      _player.playingStream.listen((p) {
        if (!_opening) _playing.add(p);
      }),
      if (Platform.isAndroid && onSound != null)
        _player.androidAudioSessionIdStream.listen((id) {
          if (id != null) onSound(id);
        }),
    ];
  }

  final AudioPlayer _player = AudioPlayer();
  final void Function(int id)? _onSound;
  late final List<StreamSubscription<Object?>> _subs;
  final _states = StreamController<EngineState>.broadcast();
  final _advanced = StreamController<int>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _playing = StreamController<bool>.broadcast();

  /// Morceaux donnés au lecteur, dans l'ordre.
  final List<Sound> _given = [];
  int _at = 0;
  EngineState _state = EngineState.idle;
  bool _opening = false;

  /// Ce qui est demandé : lecture ou pause. Pendant un changement de morceau,
  /// le lecteur n'est pas encore au courant.
  bool _wanted = false;

  /// Numéro du dernier morceau demandé.
  int _asked = 0;

  /// Les changements de liste passent un par un.
  Future<void> _turn = Future.value();

  Future<void> _queued(Future<void> Function() job) {
    final done = _turn.then((_) => job());
    return _turn = done.catchError((Object e) {
      debugPrint('Lecteur : $e');
    });
  }

  @override
  bool get playing => _opening ? _wanted : _player.playing;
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
  Duration? get duration {
    // Le lecteur en est encore au morceau d'avant.
    if (_opening || _at >= _given.length) return null;
    final Sound(:path, :length) = _given[_at];
    // Windows arrondit les FLAC à la seconde du dessous.
    final exact = Platform.isWindows && path.endsWith('.flac') && length != null && length > Duration.zero;
    return exact ? length : _player.duration;
  }

  @override
  late final Stream<Duration> positions = _player.createPositionStream(
    steps: 1200,
    minPeriod: const Duration(milliseconds: 100),
    maxPeriod: const Duration(milliseconds: 200),
  );

  void _onIndex(int? index) {
    if (index == null || _opening || index <= _at || index >= _given.length) return;
    _at = index;
    _advanced.add(_given[index].key);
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

  void _set(EngineState s) {
    if (s == _state) return;
    _state = s;
    _states.add(s);
  }

  AudioSource _source(Sound s) => AudioSource.file(s.path);

  @override
  Future<void> open(Sound now, Sound? next, {Duration at = Duration.zero, required bool play}) {
    final mine = ++_asked;
    _opening = true;
    _wanted = play;
    _playing.add(play);
    _set(EngineState.loading);
    return _queued(() async {
      // Plusieurs « suivant » de suite : seul le dernier morceau est chargé.
      if (mine != _asked) return;
      _given
        ..clear()
        ..add(now);
      if (next != null) _given.add(next);
      _at = 0;
      try {
        // La lecture tient d'un morceau à l'autre. Pour ouvrir sans jouer, il
        // faut donc l'arrêter avant.
        if (!_wanted && _player.playing) await _player.pause();
        await _player.setAudioSources(
          [_source(now), if (next != null) _source(next)],
          initialIndex: 0,
          initialPosition: at,
        );
        if (mine != _asked) return;
        _opening = false;
        _set(EngineState.ready);
        // `play` ne se termine qu'à la fin de la lecture : on ne l'attend pas.
        _wanted ? unawaited(_player.play()) : await _player.pause();
      } on PlayerInterruptedException {
        // Un autre morceau a été demandé entre-temps.
      } on Object catch (e) {
        if (mine != _asked) return;
        _opening = false;
        // Une nouvelle demande de lecture rouvrira le morceau.
        _set(EngineState.idle);
        _errors.add('$e');
      } finally {
        if (mine == _asked) {
          _opening = false;
          _playing.add(_player.playing);
        }
      }
    });
  }

  @override
  Future<void> setNext(Sound? next) => _queued(() async {
        final index = _player.currentIndex ?? _at;
        if (_given.length > index + 1) {
          await _player.removeAudioSourceRange(index + 1, _given.length);
          _given.removeRange(index + 1, _given.length);
        }
        if (next != null) {
          _given.add(next);
          await _player.addAudioSource(_source(next));
        }
      });

  @override
  Future<void> play() async {
    _wanted = true;
    // Avec un fondu, deux pistes se relaient : celle qu'on entend s'annonce.
    if (Platform.isAndroid) if (_player.androidAudioSessionId case final id?) _onSound?.call(id);
    _opening ? _playing.add(true) : unawaited(_player.play());
  }

  @override
  Future<void> pause() async {
    _wanted = false;
    _opening ? _playing.add(false) : await _player.pause();
  }

  @override
  Future<void> seek(Duration to) async {
    await _player.seek(to);
    if (_state == EngineState.ended) _set(EngineState.ready);
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume.clamp(0, 1).toDouble());

  @override
  Future<void> stop() {
    _asked++;
    _wanted = _opening = false;
    return _queued(() async {
      _given.clear();
      _at = 0;
      await _player.stop();
      await _player.clearAudioSources();
      _set(EngineState.idle);
    });
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _player.dispose();
  }
}
