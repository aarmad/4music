/// Lecture des réponses de MusicBrainz : enregistrements et albums.
library;

import '../core/text.dart';
import 'match.dart';

/// Une parution d'un enregistrement : l'album, le single ou la compilation où
/// il se trouve.
class Edition {
  const Edition({required this.id, required this.title, this.group, this.artist, this.type, this.others = const [], this.status, this.date, this.trackNo, this.discNo, this.trackTitle});

  final String id, title;

  /// Album commun à toutes ses parutions : c'est lui qui a la pochette.
  final String? group;
  final String? artist, type, status, date;
  final List<String> others;
  final int? trackNo, discNo;

  /// Titre du morceau tel qu'il est écrit sur cet album.
  final String? trackTitle;

  int? get year => int.tryParse((date ?? '').split('-').first);

  static Edition? read(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], title = json['title'], group = json['release-group'];
    if (id is! String || title is! String) return null;
    int? track, disc;
    String? name;
    for (final m in _list(json['media'])) {
      final tracks = _list(m['tracks'] ?? m['track']);
      if (tracks.isEmpty) continue;
      disc = _int(m['position']);
      track = _int(tracks.first['position']) ?? _int(tracks.first['number']) ?? (_int(m['track-offset']) ?? 0) + 1;
      name = clean('${tracks.first['title'] ?? ''}');
      break;
    }
    return Edition(
      id: id,
      title: title,
      group: group is Map ? group['id'] as String? : null,
      type: group is Map ? group['primary-type'] as String? : null,
      others: group is Map ? [for (final s in group['secondary-types'] as List? ?? const []) '$s'] : const [],
      artist: creditOf(json['artist-credit']),
      status: json['status'] as String?,
      date: clean(json['date'] as String?),
      trackNo: track,
      discNo: disc,
      trackTitle: name,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id, 'title': title, 'release-group': {'id': group, 'primary-type': type, 'secondary-types': others}, //
        if (artist != null) 'artist-credit': [{'name': artist}],
        'status': status, 'date': date,
        if (trackNo != null) 'media': [{'position': discNo, 'tracks': [{'position': trackNo, 'title': ?trackTitle}]}],
      };

  /// Un album officiel et ancien passe avant une compilation ou un pirate.
  int rank(String? album) {
    var r = 0;
    if (album != null && titleLikeness(title, album) >= .88) r += 100;
    r += switch (status) { 'Official' => 20, 'Bootleg' => -30, 'Pseudo-Release' => -25, _ => 0 };
    r += switch (type) { 'Album' => 12, 'EP' => 9, 'Single' => 6, _ => 0 };
    for (final o in others) {
      r += switch (o) { 'Compilation' => -14, 'Live' => -10, 'DJ-mix' => -20, 'Remix' => -8, 'Interview' || 'Spokenword' => -20, 'Mixtape/Street' => -4, _ => -2 };
    }
    if (various(artist)) r -= 12;
    return r;
  }
}

/// « Various Artists », dans la langue de l'appli.
bool various(String? artist) => artist != null && const {'various artists', 'various', 'divers artistes', 'artistes divers'}.contains(fold(artist));

class Recording {
  const Recording({required this.id, required this.title, required this.artist, this.duration, this.note = '', this.genre, this.editions = const []});

  final String id, title, artist, note;
  final Duration? duration;
  final String? genre;
  final List<Edition> editions;

  static Recording? read(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], title = json['title'], length = json['length'];
    if (id is! String || title is! String) return null;
    return Recording(
      id: id,
      title: title,
      artist: creditOf(json['artist-credit']) ?? '',
      duration: length is num && length > 0 ? Duration(milliseconds: length.round()) : null,
      note: json['disambiguation'] as String? ?? '',
      genre: _genre(json['genres']),
      editions: [for (final r in json['releases'] as List? ?? const []) ?Edition.read(r)],
    );
  }

  /// Le strict utile, pour garder les réponses sans remplir l'appareil.
  Map<String, Object?> toJson() => {
        'id': id, 'title': title, 'artist-credit': [{'name': artist}], 'length': duration?.inMilliseconds, 'disambiguation': note, //
        if (genre != null) 'genres': [{'name': genre, 'count': 1}],
        'releases': [for (final e in sorted(null).take(6)) e.toJson()],
      };

  /// Parutions, la plus parlante d'abord.
  List<Edition> sorted(String? album) {
    final list = [...editions]..sort((a, b) {
        final r = b.rank(album).compareTo(a.rank(album));
        return r != 0 ? r : (a.date ?? '9999').compareTo(b.date ?? '9999');
      });
    return list;
  }

  /// Écart avec la durée d'un fichier, en secondes, s'il est connu.
  double? gapTo(Duration d) => duration == null || d == Duration.zero ? null : (duration! - d).inMilliseconds.abs() / 1000;
}

/// Album seul, trouvé par son nom.
class AlbumHit {
  const AlbumHit(this.id, this.title, this.artist);

  final String id, title, artist;

  static AlbumHit? read(Object? json) => json is Map && json['id'] is String && json['title'] is String
      ? AlbumHit(json['id'] as String, json['title'] as String, creditOf(json['artist-credit']) ?? '')
      : null;
}

/// « Nora feat. Duo », tel que crédité sur le disque.
String? creditOf(Object? credit) {
  if (credit is! List) return null;
  final out = StringBuffer();
  for (final c in credit) {
    if (c is Map) out.write('${c['name'] ?? (c['artist'] as Map?)?['name'] ?? ''}${c['joinphrase'] ?? ''}');
  }
  return clean(out.toString());
}

/// Texte entre guillemets, sans danger pour la recherche.
String quoted(String s) => '"${s.replaceAll(r'\', ' ').replaceAll('"', ' ')}"';

String? _genre(Object? list) {
  Map<Object?, Object?>? best;
  for (final g in _list(list)) {
    if (g['name'] is String && (best == null || (_int(g['count']) ?? 0) > (_int(best['count']) ?? 0))) best = g;
  }
  return best == null ? null : upperFirst(best['name'] as String);
}

List<Map<Object?, Object?>> _list(Object? v) => v is List ? [for (final e in v) if (e is Map) e] : const [];
int? _int(Object? v) => v is num ? v.round() : v is String ? int.tryParse(v) : null;
