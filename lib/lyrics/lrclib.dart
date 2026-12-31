/// Paroles trouvées sur LRCLIB, calées si possible.
library;

import 'dart:convert';

import '../core/text.dart';
import '../data/database.dart' show Track;
import '../data/library.dart';
import '../infos/match.dart';
import '../infos/web.dart';
import 'lrc.dart';

class LyricsFinder {
  LyricsFinder(this.library, this.web);

  final Library library;
  final Web web;

  static const _host = 'lrclib.net';

  /// Cherche les paroles d'un morceau et les range. Rend ce qui a été trouvé :
  /// `calées`, `texte`, `instrumental`, ou `null`.
  Future<String?> find(Track t, {bool again = false}) async {
    if (t.artist == null) return null;
    final title = plainTitle(t.title), artist = mainArtist(t.artist!), seconds = (t.duration.inMilliseconds / 1000).round();
    final key = 'lrclib:${t.id}:${fold(artist)}:${fold(title)}';
    final old = await library.cached(key);
    if (old != null && (old.status == 200 || !again)) return _use(t, old.body);

    _Hit? best;
    if (t.album != null && seconds > 0) {
      final reply = await web.get(Uri.https(_host, '/api/get', {'track_name': title, 'artist_name': artist, 'album_name': t.album!, 'duration': '$seconds'}));
      if (reply.ok) best = _Hit.read(reply.json);
    }
    if (best == null || !best.synced && !best.instrumental) {
      final reply = await web.get(Uri.https(_host, '/api/search', {'track_name': title, 'artist_name': artist}));
      final list = reply.json;
      if (reply.ok && list is List) {
        final other = _choose([for (final j in list) ?_Hit.read(j)], title, artist, t.duration);
        if (other != null && (best == null || other.synced)) best = other;
      }
    }
    final body = best == null ? '' : jsonEncode({'instrumental': best.instrumental, 'text': best.instrumental ? '' : best.text});
    await library.remember(key, best == null ? 404 : 200, body);
    return _use(t, body);
  }

  Future<String?> _use(Track t, String body) async {
    if (body.isEmpty) return null;
    final m = jsonDecode(body) as Map;
    if (m['instrumental'] == true) {
      await library.setFacts([t.id], Source.web, {Field.instrumental: '1'});
      return 'instrumental';
    }
    final text = m['text'] as String;
    await library.setLyrics(t.id, LyricSource.lrclib, text);
    return parseLyrics(text).synced ? 'calées' : 'texte';
  }

  /// Des paroles calées sur une autre version défileraient à côté : la durée
  /// doit être presque la même.
  _Hit? _choose(List<_Hit> list, String title, String artist, Duration duration) {
    final d = duration.inMilliseconds / 1000;
    _Hit? best;
    var top = 0.0;
    for (final h in list) {
      if (titleLikeness(title, h.title) < .85 || artistLikeness(artist, h.artist) < .8) continue;
      final gap = d == 0 ? 0 : (h.seconds - d).abs();
      if (gap > (h.synced ? 2.6 : 8)) continue;
      final v = (h.synced ? 10 : (h.instrumental ? 4 : 5)) - gap + titleLikeness(title, h.title);
      if (best == null || v > top) (best, top) = (h, v);
    }
    return best;
  }
}

class _Hit {
  const _Hit(this.title, this.artist, this.seconds, this.text, {required this.synced, required this.instrumental});

  final String title, artist, text;
  final double seconds;
  final bool synced, instrumental;

  static _Hit? read(Object? j) {
    if (j is! Map || j['trackName'] is! String || j['artistName'] is! String) return null;
    final calm = j['instrumental'] == true, timed = clean(j['syncedLyrics'] as String?) == null ? null : j['syncedLyrics'] as String;
    final synced = timed != null && parseLyrics(timed).synced;
    final text = synced ? timed : (j['plainLyrics'] as String? ?? '');
    if (text.trim().isEmpty && !calm) return null;
    return _Hit(j['trackName'] as String, j['artistName'] as String, (j['duration'] as num?)?.toDouble() ?? 0, text, synced: synced, instrumental: calm && text.trim().isEmpty);
  }
}
