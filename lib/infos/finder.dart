/// Reconnaît un morceau et trouve sa pochette. D'abord par le son (AcoustID),
/// puis par le nom (MusicBrainz) ; la pochette vient de Cover Art Archive.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;

import '../core/text.dart';
import '../data/library.dart';
import '../data/prefs.dart';
import '../import/filename.dart';
import 'analyse.dart';
import 'match.dart';
import 'musicbrainz.dart';
import 'web.dart';

import '../data/database.dart' show Track;

typedef Read = Future<Analysis?> Function(String path, {bool print, bool loudness});

/// Ce qu'on croit savoir d'un morceau avant de chercher.
class Hint {
  const Hint({this.title, this.artist, this.album, this.fromName = false});

  final String? title, artist, album;

  /// Vrai si le titre ne vient que du nom du fichier.
  final bool fromName;
}

class Found {
  const Found(this.recording, this.edition, {required this.sure});

  final Recording recording;
  final Edition? edition;

  /// Faux quand la ressemblance laisse un doute : le morceau est « à vérifier ».
  final bool sure;

  /// Le titre écrit sur l'album, plus soigné que celui de l'enregistrement.
  String get title {
    final written = edition?.trackTitle;
    return tidyTitle(written != null && titleLikeness(written, recording.title) >= .9 ? written : recording.title);
  }

  Map<String, String?> get facts => {
        Field.title: title,
        Field.artist: clean(recording.artist),
        Field.genre: recording.genre,
        Field.recording: recording.id,
        ...albumFacts,
      };

  Map<String, String?> get albumFacts => {
        if (edition != null) ...{
          Field.album: edition!.title,
          Field.albumArtist: various(edition!.artist) ? 'Divers artistes' : edition!.artist,
          Field.year: edition!.year?.toString(),
          Field.trackNo: edition!.trackNo?.toString(),
          Field.discNo: edition!.discNo?.toString(),
          Field.release: edition!.id,
          Field.group: edition!.group,
        },
      };
}

class Finder {
  Finder(this.library, this.prefs, this.web, {this.read = analyse});

  final Library library;
  final Prefs prefs;
  final Web web;
  final Read read;

  static const _mb = 'musicbrainz.org', _caa = 'coverartarchive.org';

  Future<Hint> hintOf(Track t) async {
    final facts = await library.facts(t.id);
    String? known(String f) => clean(facts[f]?[Source.user]) ?? facts[f]?[Source.tags];
    final guess = guessFromName(t.originalName);
    return Hint(
      title: known(Field.title) ?? guess.title,
      artist: known(Field.artist) ?? guess.artist,
      album: known(Field.album),
      fromName: known(Field.title) == null,
    );
  }

  /// [again] redemande ce qui n'avait rien donné.
  Future<Found?> find(Track t, {bool again = false}) async {
    final hint = await hintOf(t);
    return await _bySound(t, hint, again) ?? await _byName(t, hint, again);
  }

  // --- Par le son ------------------------------------------------------------

  bool get canListen => (prefs.acoustidKey ?? '').isNotEmpty && (prefs.acoustidUser ?? '').isNotEmpty;

  Future<Found?> _bySound(Track t, Hint hint, bool again) async {
    if (!canListen) return null;
    final list = await _kept('acoustid:${t.id}', again, () => _listen(t));
    if (list == null || list.isEmpty) return null;
    final most = list.fold<num>(1, (m, r) => (r['sources'] as num) > m ? r['sources'] as num : m);
    double value(Map<String, Object?> r) {
      final gap = r['duration'] is num ? ((r['duration'] as num) - t.duration.inMilliseconds / 1000).abs() : 5.0;
      var v = (r['score'] as num) + .35 * (r['sources'] as num) / most;
      v -= gap <= 3 ? 0 : (gap <= 8 ? .05 : (gap <= 15 ? .15 : .4));
      if (hint.title != null && titleLikeness(hint.title!, r['title'] as String) >= .8) v += .3;
      if (hint.artist != null && artistLikeness(hint.artist!, r['artist'] as String) >= .8) v += .2;
      if (!_sameKinds(hint, r['title'] as String)) v -= .15;
      return v;
    }

    final sorted = [...list]..sort((a, b) => value(b).compareTo(value(a)));
    final best = sorted.first;
    String name(Map<String, Object?> r) => '${fold(plainTitle(r['title'] as String))}\n${fold(mainArtist(r['artist'] as String))}';
    final total = list.fold<num>(0, (s, r) => s + (r['sources'] as num)), same = list.where((r) => name(r) == name(best)).fold<num>(0, (s, r) => s + (r['sources'] as num));
    final agrees = hint.title != null && titleLikeness(hint.title!, best['title'] as String) >= .8;
    final sure = (best['score'] as num) >= .8 && (agrees || same >= total * .6);
    if (!sure && (best['score'] as num) < .5) return null;
    final full = await recording(best['id'] as String, again) ?? Recording(id: best['id'] as String, title: best['title'] as String, artist: best['artist'] as String);
    return Found(full, full.sorted(hint.album).firstOrNull, sure: sure);
  }

  Future<List<Map<String, Object?>>?> _listen(Track t) async {
    final heard = await read(library.paths.audioFile(t.id, t.ext).path, print: true);
    if (heard?.print == null) return const [];
    final reply = await web.post(Uri.https('api.acoustid.org', '/v2/lookup'), {
      'format': 'json',
      'meta': 'recordings sources',
      'duration': '${(t.duration.inMilliseconds / 1000).round()}',
      'fingerprint': heard!.print!,
    }, headers: {'Acoustid-App-Key': prefs.acoustidKey!, 'Acoustid-User-Key': prefs.acoustidUser!});
    final json = reply.json;
    if (json is! Map) return null;
    if (json['status'] != 'ok') {
      final code = (json['error'] as Map?)?['code'];
      // Une clé refusée se voit dans les réglages, et la recherche continue par le nom.
      if (code == 4 || code == 6 || code == 21) await prefs.set('acoustid_refus', code == 4 ? 'appli' : 'compte');
      return null;
    }
    await prefs.set('acoustid_refus', null);
    return [
      for (final r in json['results'] as List? ?? const [])
        if (r is Map)
          for (final rec in r['recordings'] as List? ?? const [])
            if (rec is Map && rec['title'] is String)
              {
                'id': rec['id'],
                'title': rec['title'],
                'artist': creditOf(rec['artists']) ?? '',
                'duration': rec['duration'],
                'sources': rec['sources'] ?? 1,
                'score': r['score'] ?? 0,
              },
    ];
  }

  // --- Par le nom ------------------------------------------------------------

  Future<Found?> _byName(Track t, Hint hint, bool again) async {
    final title = hint.title;
    if (title == null || fold(title).isEmpty) return null;
    final artist = hint.artist;
    if (artist == null) return _byTitle(t, hint, again);
    final got = await _named(t, hint, title, artist, again);
    if (got != null || !hint.fromName) return got;
    // « Titre - Artiste » plutôt que « Artiste - Titre ».
    return _named(t, hint, artist, title, again);
  }

  Future<Found?> _named(Track t, Hint hint, String title, String artist, bool again) async {
    final main = mainArtist(artist);
    final list = await _search('recording:${quoted(plainTitle(title))} AND artist:${quoted(main)}', again);
    Recording? best;
    var top = 0.0, likeTitle = 0.0, likeArtist = 0.0;
    for (final r in list) {
      final a = titleLikeness(title, r.title), b = artistLikeness(artist, r.artist);
      if (a < .8 || b < .75) continue;
      final gap = r.gapTo(t.duration), pick = r.sorted(hint.album).firstOrNull;
      final v = 2 * a + 2 * b - (gap == null ? .5 : (gap > 30 ? 1.5 : gap / 20)) + (pick == null ? -.5 : pick.rank(hint.album) / 60) - (_sameKinds(hint, '${r.title} ${r.note}') ? 0 : .6);
      if (best == null || v > top) (best, top, likeTitle, likeArtist) = (r, v, a, b);
    }
    if (best == null) return null;
    final gap = best.gapTo(t.duration);
    final sure = likeTitle >= .9 && likeArtist >= .85 && (gap == null || gap <= 6) && _sameKinds(hint, '${best.title} ${best.note}');
    return Found(best, best.sorted(hint.album).firstOrNull, sure: sure);
  }

  /// Sans artiste, un titre ne suffit pas : il faut un seul candidat possible,
  /// de même durée, et le résultat reste à vérifier.
  Future<Found?> _byTitle(Track t, Hint hint, bool again) async {
    if (t.duration < const Duration(seconds: 20)) return null;
    final ms = t.duration.inMilliseconds;
    final list = [
      for (final r in await _search('recording:${quoted(plainTitle(hint.title!))} AND dur:[${ms - 2500} TO ${ms + 2500}]', again))
        if (titleLikeness(hint.title!, r.title) >= .95 && (r.gapTo(t.duration) ?? 9) <= 2.5) r,
    ];
    if (list.isEmpty || {for (final r in list) fold(mainArtist(r.artist))}.length != 1) return null;
    final best = list.reduce((a, b) => (b.sorted(hint.album).firstOrNull?.rank(hint.album) ?? -99) > (a.sorted(hint.album).firstOrNull?.rank(hint.album) ?? -99) ? b : a);
    return Found(best, best.sorted(hint.album).firstOrNull, sure: false);
  }

  Future<List<Recording>> _search(String query, bool again) async {
    final list = await _kept('mb:$query', again, () async {
      final reply = await web.get(Uri.https(_mb, '/ws/2/recording', {'query': query, 'fmt': 'json', 'limit': '25'}));
      final json = reply.json;
      if (!reply.ok || json is! Map) return null;
      return [for (final r in json['recordings'] as List? ?? const []) ?Recording.read(r)?.toJson()];
    });
    return [for (final r in list ?? const <Map<String, Object?>>[]) ?Recording.read(r)];
  }

  Future<Recording?> recording(String id, [bool again = false]) async {
    final list = await _kept('mbid:$id', again, () async {
      final reply = await web.get(Uri.https(_mb, '/ws/2/recording/$id', {'inc': 'artist-credits+releases+release-groups+media+genres', 'fmt': 'json'}));
      if (reply.status == 404) return const [];
      return reply.ok ? [?Recording.read(reply.json)?.toJson()] : null;
    });
    return Recording.read(list?.firstOrNull);
  }

  bool _sameKinds(Hint hint, String other) {
    final a = recordingKinds('${hint.title ?? ''} ${hint.album ?? ''}'), b = recordingKinds(other);
    return b.difference(a).isEmpty && a.difference(b).isEmpty;
  }

  // --- Pochette --------------------------------------------------------------

  /// Complète l'album et la pochette d'un morceau dont le nom est connu.
  /// Rend vrai si quelque chose a été trouvé.
  Future<bool> dress(Track t, {bool again = false}) async {
    final facts = await library.facts(t.id);
    String? known(String f) => facts[f]?[Source.web] ?? facts[f]?[Source.tags];
    var group = known(Field.group), release = known(Field.release);
    var found = false;
    if (group == null && release == null) {
      if (t.album != null && t.artist != null) group = await _album(t.album!, t.albumArtist ?? t.artist!, again);
      if (group == null && t.artist != null) {
        final hint = Hint(title: t.title, artist: t.artist, album: t.album);
        final got = await _named(t, hint, t.title, t.artist!, again);
        final gap = got?.recording.gapTo(t.duration);
        final edition = got?.edition;
        // Un album d'un autre nom que celui des tags donnerait une fausse pochette.
        final fits = edition != null && (t.album == null || titleLikeness(t.album!, edition.title) >= .8);
        if (fits && (got!.sure || (gap ?? 0) <= 15)) {
          group = edition.group;
          release = edition.id;
          found = true;
          await library.setFacts([t.id], Source.web, {...got.albumFacts, Field.recording: got.recording.id, Field.genre: got.recording.genre});
        }
      }
    }
    if (t.cover != null) return found;
    for (final path in [if (group != null) 'release-group/$group', if (release != null) 'release/$release']) {
      final cover = await _picture(path, again);
      if (cover == null) continue;
      await library.setFacts([t.id], Source.web, {Field.cover: cover});
      return true;
    }
    return found;
  }

  Future<String?> _album(String album, String artist, bool again) async {
    final by = various(artist) ? 'Various Artists' : mainArtist(artist);
    final list = await _kept('mbalbum:$by\n$album', again, () async {
      final reply = await web.get(Uri.https(_mb, '/ws/2/release-group', {'query': 'releasegroup:${quoted(plainTitle(album))} AND artist:${quoted(by)}', 'fmt': 'json', 'limit': '8'}));
      final json = reply.json;
      if (!reply.ok || json is! Map) return null;
      return [
        for (final g in json['release-groups'] as List? ?? const [])
          if (AlbumHit.read(g) case final a?) {'id': a.id, 'title': a.title, 'artist-credit': [{'name': a.artist}]},
      ];
    });
    AlbumHit? best;
    var top = 0.0;
    for (final a in [for (final g in list ?? const <Map<String, Object?>>[]) ?AlbumHit.read(g)]) {
      final x = titleLikeness(album, a.title), y = artistLikeness(by, a.artist);
      if (x < .85 || y < .75 || x + y <= top) continue;
      (best, top) = (a, x + y);
    }
    return best?.id;
  }

  Future<String?> _picture(String path, bool again) async {
    final key = 'caa:$path', old = await library.cached(key);
    if (old != null && old.body.isNotEmpty && library.paths.coverFile(old.body).existsSync()) return old.body;
    if (old != null && old.body.isEmpty && !again) return null;
    final reply = await web.get(Uri.https(_caa, '/$path/front-1200'), limit: 12000000);
    if (reply.status != 200 && reply.status != 404 && reply.status != 413) return null;
    final name = reply.ok ? await library.storeCover(reply.bytes, sha256.convert(reply.bytes).toString()) : null;
    await library.remember(key, reply.status, name ?? '');
    return name;
  }

  // --- Mémoire ---------------------------------------------------------------

  /// Réponse déjà connue, sinon [ask], dont le résultat est gardé. Une réponse
  /// illisible (`null`) n'est pas gardée.
  Future<List<Map<String, Object?>>?> _kept(String key, bool again, Future<List<Map<String, Object?>>?> Function() ask) async {
    final short = key.length > 120 ? '${key.substring(0, 40)}${sha256.convert(utf8.encode(key))}' : key;
    final old = await library.cached(short);
    if (old != null) {
      final list = [for (final e in jsonDecode(old.body) as List) (e as Map).cast<String, Object?>()];
      if (list.isNotEmpty || !again) return list;
    }
    final list = await ask();
    if (list != null) await library.remember(short, list.isEmpty ? 404 : 200, jsonEncode(list));
    return list;
  }
}
