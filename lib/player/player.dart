/// Le lecteur : relie la file d'attente, la bibliothèque et le moteur audio.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../data/library.dart';
import '../data/mixes.dart';
import '../data/prefs.dart';
import 'engine.dart';
import 'play_queue.dart';

class Player extends ChangeNotifier {
  Player(this.library, this.prefs, this.engine, {math.Random? random, DateTime Function()? now})
      : queue = PlayQueue(random: random),
        _random = random ?? math.Random(),
        _now = now ?? DateTime.now {
    _subs = [
      engine.playingChanges.listen(_onPlaying),
      engine.states.listen(_onState),
      engine.advanced.listen(_onAdvanced),
      engine.positions.listen(_onPosition),
      engine.errors.listen(_onError),
    ];
    library.addListener(_onLibrary);
    prefs.addListener(_applyVolume);
    _applyVolume();
  }

  final Library library;
  final Prefs prefs;
  final AudioEngine engine;
  final PlayQueue queue;
  final math.Random _random;
  final DateTime Function() _now;
  late final List<StreamSubscription<Object?>> _subs;

  /// Avancée du morceau, plusieurs fois par seconde.
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  /// Dernier problème de lecture, à montrer une fois.
  final ValueNotifier<String?> problem = ValueNotifier(null);

  /// Clé du morceau préparé dans le moteur, ou `null`.
  int? _next;
  int _failures = 0;

  Track? get current => queue.current == null ? null : library.track(queue.current!.trackId);
  bool get playing => engine.playing;
  bool get loading => engine.state == EngineState.loading;
  bool get isEmpty => queue.isEmpty;

  Duration get duration {
    final exact = engine.duration;
    return exact != null && exact > Duration.zero ? exact : current?.duration ?? Duration.zero;
  }

  // --- Commandes -------------------------------------------------------------

  /// Remplace la file et lance la lecture. En aléatoire sans [index], le
  /// premier morceau est tiré au sort.
  Future<void> playAll(List<Track> tracks, {int? index, String? origin, bool? shuffled}) async {
    if (tracks.isEmpty) return;
    queue.play([for (final t in tracks) t.id], start: index, from: origin, shuffled: shuffled ?? queue.shuffle);
    await _open(play: true);
  }

  Future<void> toggle() => playing ? pause() : play();

  Future<void> play() async {
    if (queue.isEmpty) return;
    if (engine.state == EngineState.idle) return _open(play: true, at: position.value);
    if (engine.state == EngineState.ended) await engine.seek(Duration.zero);
    await engine.play();
  }

  Future<void> pause() async {
    await engine.pause();
    _save();
  }

  Future<void> next() async {
    if (!queue.advance(automatic: false)) return;
    await _open(play: true);
  }

  /// Revient au début du morceau, ou au précédent si on y est déjà.
  Future<void> previous() async {
    if (position.value > const Duration(seconds: 4) || queue.previous == null) return seek(Duration.zero);
    queue.back();
    await _open(play: true);
  }

  Future<void> seek(Duration to) async {
    final max = duration;
    final target = to.isNegative ? Duration.zero : (max > Duration.zero && to > max ? max : to);
    position.value = target;
    _last = target;
    await engine.seek(target);
    _save();
    notifyListeners();
  }

  Future<void> jump(int key) async {
    if (queue.jumpTo(key)) {
      await _open(play: true);
    } else {
      await seek(Duration.zero);
      await play();
    }
  }

  Future<void> playNext(List<Track> tracks) => _add(tracks, queue.playNext);
  Future<void> addNext(List<Track> tracks) => _add(tracks, queue.addNext);

  Future<void> _add(List<Track> tracks, void Function(List<String>) insert) async {
    final empty = queue.isEmpty;
    insert([for (final t in tracks) t.id]);
    if (empty) return _open(play: true);
    _changed();
  }

  void moveUpcoming(int from, int to) {
    queue.moveUpcoming(from, to);
    _changed();
  }

  void removeFromQueue(int key) {
    queue.removeKey(key);
    _changed();
  }

  void clearUpcoming() {
    queue.clearUpcoming();
    _changed();
  }

  void shuffleUpcoming() {
    queue.shuffleUpcoming();
    _changed();
  }

  void toggleShuffle() {
    queue.shuffle = !queue.shuffle;
    _changed();
  }

  void cycleRepeat() {
    queue.repeat = Repeat.values[(queue.repeat.index + 1) % Repeat.values.length];
    _changed();
  }

  void setRepeat(Repeat mode) {
    queue.repeat = mode;
    _changed();
  }

  void _changed() {
    _extend();
    _syncNext();
    _save();
    notifyListeners();
  }

  // --- Volume ----------------------------------------------------------------

  double _fade = 1;
  double? _beforeMute;

  double get volume => prefs.volume;
  bool get muted => volume == 0;

  Future<void> setVolume(double v) => prefs.set('volume', v.clamp(0, 1).toStringAsFixed(3));

  Future<void> toggleMute() {
    if (muted) return setVolume(_beforeMute ?? .7);
    _beforeMute = volume;
    return setVolume(0);
  }

  /// Part du volume gardée pour que tous les morceaux sonnent aussi fort.
  /// Le son n'est que baissé, jamais poussé : aucune saturation possible.
  static double levelFor(double? gain) => math.min(1, math.pow(10, ((gain ?? -8) + 4) / 20)).toDouble();

  void _applyVolume() {
    // L'oreille perçoit le volume de façon logarithmique : le carré rend la
    // course du curseur régulière.
    final base = prefs.volume * prefs.volume;
    final level = prefs.evenVolume ? levelFor(current?.gain) : 1.0;
    unawaited(engine.setVolume(base * level * _fade));
  }

  // --- Minuteur de veille ----------------------------------------------------

  Timer? _sleep, _fading;
  DateTime? _sleepAt;
  bool _sleepAtEnd = false;

  /// Heure d'arrêt prévue.
  DateTime? get sleepAt => _sleepAt;
  bool get sleepAtEnd => _sleepAtEnd;
  bool get sleeping => _sleepAtEnd || _sleepAt != null;

  void sleepIn(Duration? after) {
    _clearSleep();
    if (after != null) {
      _sleepAt = _now().add(after);
      final fade = after < const Duration(seconds: 20) ? Duration.zero : const Duration(seconds: 8);
      _sleep = Timer(after - fade, () => _fadeOut(fade));
    }
    _changed();
  }

  /// S'arrête à la fin du morceau en cours.
  void sleepAfterTrack() {
    _clearSleep();
    _sleepAtEnd = true;
    _changed();
  }

  void _clearSleep() {
    _sleep?.cancel();
    _fading?.cancel();
    _sleepAt = null;
    _sleepAtEnd = false;
    if (_fade != 1) {
      _fade = 1;
      _applyVolume();
    }
  }

  void _fadeOut(Duration time) {
    const tick = Duration(milliseconds: 200);
    var left = time.inMilliseconds;
    _fading = Timer.periodic(tick, (t) async {
      left -= tick.inMilliseconds;
      if (left > 0 && playing) {
        _fade = left / time.inMilliseconds;
        _applyVolume();
        return;
      }
      t.cancel();
      await pause();
      _clearSleep();
      notifyListeners();
    });
  }

  // --- Suivi du moteur -------------------------------------------------------

  Sound? _sound(QueueItem? item) {
    final t = item == null ? null : library.track(item.trackId);
    return t == null ? null : Sound(item!.key, library.audioFile(t).path, length: t.duration);
  }

  QueueItem? get _wanted => _sleepAtEnd ? null : queue.automaticNext;

  Future<void> _open({required bool play, Duration at = Duration.zero}) async {
    _endListening();
    final now = _sound(queue.current);
    if (now == null) {
      _next = null;
      position.value = Duration.zero;
      await engine.stop();
      _save();
      notifyListeners();
      return;
    }
    _extend();
    final next = _sound(_wanted);
    _next = next?.key;
    position.value = at;
    _last = at;
    _beginListening();
    _applyVolume();
    notifyListeners();
    _save();
    await engine.open(now, next, at: at, play: play);
  }

  void _syncNext() {
    if (queue.current == null) return;
    final next = _sound(_wanted);
    if (next?.key == _next) return;
    _next = next?.key;
    unawaited(engine.setNext(next));
  }

  /// Prolonge la file avec des morceaux proches quand on arrive au bout.
  void _extend() {
    if (!prefs.endless || queue.repeat != Repeat.off || queue.current == null) {
      if (!prefs.endless || queue.repeat != Repeat.off) queue.dropSuggestions();
      return;
    }
    if (queue.upcoming.length > 1) return;
    final seeds = library.pick([for (final i in queue.items.reversed.take(5)) i.trackId]);
    // Les 60 derniers passés ne reviennent pas tout de suite.
    final heard = {for (final i in queue.items.reversed.take(60)) i.trackId};
    final more = similar(library, seeds, except: heard, count: 10, random: _random);
    if (more.isNotEmpty) queue.suggest([for (final t in more) t.id]);
  }

  void _onAdvanced(int key) {
    _endListening();
    _failures = 0;
    _next = null;
    if (key != queue.current?.key && !queue.jumpTo(key)) {
      // Le morceau préparé a été retiré de la file au même instant.
      unawaited(_open(play: true));
      return;
    }
    position.value = Duration.zero;
    _last = Duration.zero;
    _beginListening();
    _applyVolume();
    _changed();
  }

  void _onState(EngineState s) {
    if (s == EngineState.ready) _failures = 0;
    if (s == EngineState.ended) unawaited(_onEnded());
    notifyListeners();
  }

  Future<void> _onEnded() async {
    _endListening();
    if (_sleepAtEnd) {
      _clearSleep();
      final more = queue.advance(automatic: false);
      await engine.pause();
      if (more) {
        await _open(play: false);
      } else {
        await seek(Duration.zero);
      }
      return;
    }
    if (queue.advance(automatic: true)) return _open(play: true);
    await engine.pause();
    await seek(Duration.zero);
    _beginListening();
  }

  Future<void> _onError(String message) async {
    debugPrint('Lecture impossible : $message');
    final t = current;
    problem.value = t == null ? 'Lecture impossible' : 'Impossible de lire « ${t.title} »';
    // Trois échecs de suite : ce n'est plus la faute d'un seul fichier.
    if (++_failures > 3 || !queue.advance(automatic: false)) {
      await engine.pause();
      notifyListeners();
      return;
    }
    await _open(play: true);
  }

  void _onPlaying(bool on) {
    if (on) _last = position.value;
    notifyListeners();
  }

  void _onLibrary() {
    final gone = {for (final i in queue.items) if (!library.has(i.trackId)) i.trackId};
    if (gone.isEmpty) {
      notifyListeners();
      return;
    }
    var hit = false;
    for (final id in gone) {
      hit = queue.forget(id) || hit;
    }
    if (hit) {
      unawaited(_open(play: playing));
    } else {
      _changed();
    }
  }

  // --- Historique ------------------------------------------------------------

  Duration _last = Duration.zero, _heard = Duration.zero;
  String? _heardTrack;
  int _heardAt = 0;
  Future<String?>? _play;
  int _savedAt = 0;

  void _onPosition(Duration p) {
    if (engine.state == EngineState.loading) return;
    final step = p - _last;
    // Un saut dans le morceau n'est pas du temps écouté.
    if (playing && step > Duration.zero && step < const Duration(seconds: 2)) _heard += step;
    _last = p;
    position.value = p;
    final t = current;
    if (t == null) return;
    if (_play == null && _heardTrack == t.id && _counts(t)) {
      _play = library.addPlay(t.id, _heardAt, _heard);
    }
    final now = _now().millisecondsSinceEpoch;
    if (playing && now - _savedAt > 15000) _save();
  }

  /// Une écoute compte après trente secondes, ou la moitié d'un morceau court.
  bool _counts(Track t) {
    final half = t.duration ~/ 2;
    const enough = Duration(seconds: 30);
    return _heard >= (half < enough && half > Duration.zero ? half : enough);
  }

  void _beginListening() {
    _heard = Duration.zero;
    _heardTrack = current?.id;
    _heardAt = _now().millisecondsSinceEpoch;
    _play = null;
  }

  void _endListening() {
    final play = _play, heard = _heard;
    _play = null;
    _heardTrack = null;
    if (play != null) {
      unawaited(play.then((id) => id == null ? null : library.extendPlay(id, heard)));
    }
  }

  // --- Mémoire ---------------------------------------------------------------

  void _save() {
    _savedAt = _now().millisecondsSinceEpoch;
    final json = queue.toJson()..['at'] = position.value.inMilliseconds;
    unawaited(prefs.set('file_attente', jsonEncode(json), quiet: true));
  }

  /// Retrouve la file et la position de la dernière fois, sans lancer le son.
  Future<void> restore() async {
    final saved = prefs.json('file_attente');
    if (saved == null) return;
    try {
      queue.restore(saved, library.has);
    } on Object catch (e) {
      debugPrint('File d\'attente illisible : $e');
      return;
    }
    if (queue.current == null) return;
    await _open(play: false, at: Duration(milliseconds: (saved['at'] as num?)?.toInt() ?? 0));
  }

  @override
  Future<void> dispose() async {
    _endListening();
    _save();
    _clearSleep();
    library.removeListener(_onLibrary);
    prefs.removeListener(_applyVolume);
    for (final s in _subs) {
      await s.cancel();
    }
    await engine.dispose();
    super.dispose();
  }
}
