/// Travail automatique après un ajout : infos, pochette, paroles et volume.
///
/// Trois files avancent chacune à leur rythme, un morceau à la fois. Une
/// coupure du réseau ou un service débordé ne perd rien : le travail reste
/// inscrit dans la base et reprend plus tard, même après un redémarrage.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../data/library.dart';
import '../data/prefs.dart';
import '../lyrics/lrclib.dart';
import 'analyse.dart';
import 'finder.dart';
import 'web.dart';

class Worker extends ChangeNotifier {
  Worker(this.library, this.prefs, this.web, {this.read = analyse})
      : finder = Finder(library, prefs, web, read: read),
        lyrics = LyricsFinder(library, web);

  final Library library;
  final Prefs prefs;
  final Web web;
  final Read read;
  final Finder finder;
  final LyricsFinder lyrics;

  late final List<_Line> _lines = [
    _Line(() => prefs.findInfos ? {TaskKind.infos, TaskKind.cover} : const {}),
    _Line(() => prefs.findLyrics ? {TaskKind.lyrics} : const {}),
    _Line(() => prefs.evenVolume ? {TaskKind.loudness} : const {}),
  ];

  /// Morceaux dont une recherche demandée à la main doit ignorer les anciens échecs.
  final Set<String> _again = {};

  bool _started = false, _closed = false;
  bool? _infos, _lyrics, _even;
  String? _keys;

  /// Vrai quand le réseau manque : le travail reprendra tout seul.
  bool offline = false;

  /// Travaux en cours, au plus un par file.
  Iterable<TrackTask> get current => _lines.map((l) => l.task).nonNulls;
  bool isBusy(String trackId, TaskKind kind) => current.any((t) => t.trackId == trackId && t.kind == kind);

  void start() {
    if (_started) return;
    _started = true;
    _remember();
    library.work.addListener(wake);
    prefs.addListener(_changed);
    for (final line in _lines) {
      unawaited(_run(line));
    }
  }

  @override
  void dispose() {
    _closed = true;
    if (_started) {
      library.work.removeListener(wake);
      prefs.removeListener(_changed);
    }
    wake();
    web.close();
    super.dispose();
  }

  /// Reprend tout de suite : du nouveau travail, ou l'appli revient à l'écran.
  void wake() {
    for (final l in _lines) {
      l.wake();
    }
  }

  void _remember() {
    _infos = prefs.findInfos;
    _lyrics = prefs.findLyrics;
    _even = prefs.evenVolume;
    _keys = '${prefs.acoustidKey}\n${prefs.acoustidUser}';
  }

  void _changed() {
    final keys = '${prefs.acoustidKey}\n${prefs.acoustidUser}';
    // De nouvelles clés donnent une chance de plus aux morceaux douteux.
    if (keys != _keys && finder.canListen) unawaited(search([for (final t in library.tracks) if (t.toCheck) t.id], kinds: {TaskKind.infos}));
    if (keys != _keys || _infos != prefs.findInfos || _lyrics != prefs.findLyrics || _even != prefs.evenVolume) wake();
    _remember();
  }

  /// Relance les recherches d'un ou plusieurs morceaux, à la demande.
  Future<void> search(Iterable<String> ids, {Set<TaskKind>? kinds}) async {
    for (final t in library.pick(ids)) {
      _again.add(t.id);
      await library.schedule([t.id], kinds ?? {
        if (t.toCheck || t.artist == null) TaskKind.infos,
        if (t.cover == null || t.album == null) TaskKind.cover,
        if (!t.hasSyncedLyrics) TaskKind.lyrics,
      });
    }
    _tell();
  }

  void _tell() {
    if (!_closed) notifyListeners();
  }

  Future<void> _run(_Line line) async {
    while (!_closed) {
      final kinds = line.kinds();
      final task = kinds.isEmpty ? null : await library.nextTask(kinds, infosFirst: prefs.findInfos);
      if (_closed) return;
      if (task == null) {
        // Rien à faire : on attend du nouveau, ou l'heure d'un nouvel essai.
        final next = kinds.isEmpty ? null : await library.nextRetry(kinds);
        final wait = next == null ? null : Duration(milliseconds: math.max(1000, next - DateTime.now().millisecondsSinceEpoch));
        await line.rest(wait == null || wait > const Duration(hours: 1) ? const Duration(hours: 1) : wait);
        continue;
      }
      line.task = task;
      _tell();
      Duration? pause;
      try {
        final note = await _do(task);
        if (_closed) return;
        await library.finishTask(task, TaskState.done, detail: note);
        line.misses = 0;
        offline = false;
      } on Offline {
        offline = true;
        pause = Duration(seconds: math.min(900, 20 << math.min(line.misses++, 6)));
      } on Busy catch (b) {
        pause = b.wait + const Duration(milliseconds: 500);
      } on Object catch (e, s) {
        if (_closed) return;
        // Un vrai imprévu : quelques essais espacés, puis on laisse ce morceau.
        debugPrint('Travail ${task.kind.name} de ${task.trackId} : $e\n$s');
        final last = task.attempts >= 3;
        await library.finishTask(task, last ? TaskState.failed : TaskState.pending, detail: '$e', retry: last ? null : Duration(minutes: 10 * (task.attempts + 1)));
      } finally {
        line.task = null;
        _tell();
      }
      if (pause != null) await line.rest(pause);
    }
  }

  Future<String?> _do(TrackTask task) async {
    final t = library.track(task.trackId);
    if (t == null) return 'absent';
    final again = _again.contains(t.id);
    switch (task.kind) {
      case TaskKind.infos:
        final found = await finder.find(t, again: again);
        await library.setFacts([t.id], Source.web, found == null ? {Field.doubt: '1'} : {...found.facts, Field.doubt: found.sure ? '0' : '1'});
        return found == null ? 'rien' : null;
      case TaskKind.cover:
        return await finder.dress(t, again: again) ? null : 'rien';
      case TaskKind.lyrics:
        if (t.hasSyncedLyrics) return null;
        final got = await lyrics.find(t, again: again);
        _again.remove(t.id);
        return got ?? 'rien';
      case TaskKind.loudness:
        final a = await read(library.paths.audioFile(t.id, t.ext).path, loudness: true);
        if (a == null) return 'illisible';
        await library.setGain(t.id, a.gain, duration: a.duration);
        return null;
    }
  }
}

/// Une file : son travail en cours et son repos, qu'un événement peut couper.
class _Line {
  _Line(this.kinds);

  final Set<TaskKind> Function() kinds;
  TrackTask? task;
  int misses = 0;
  Completer<void>? _rest;
  bool _called = false;

  void wake() {
    _called = true;
    final r = _rest;
    if (r != null && !r.isCompleted) r.complete();
  }

  Future<void> rest(Duration time) async {
    // Un appel arrivé pendant le travail compte aussi.
    if (_called) {
      _called = false;
      return;
    }
    final r = _rest = Completer<void>();
    final timer = Timer(time, () {
      if (!r.isCompleted) r.complete();
    });
    await r.future;
    timer.cancel();
    _rest = null;
    _called = false;
  }
}
