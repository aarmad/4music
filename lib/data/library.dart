/// La bibliothèque : morceaux, paroles, favoris, playlists et historique.
///
/// Tout est lu une fois au démarrage puis gardé en mémoire : les écrans n'ont
/// jamais à attendre. Chaque écriture passe par la base, puis rafraîchit
/// seulement ce qui a changé.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../core/hlc.dart';
import '../core/paths.dart';
import '../core/rank.dart';
import '../core/text.dart';
import '../import/filename.dart';
import '../import/tags.dart';
import '../lyrics/lrc.dart';
import 'database.dart';

/// Provenances des informations, de la plus sûre à la moins sûre.
abstract final class Source {
  static const user = 'user', tags = 'tags', web = 'musicbrainz', name = 'filename';
  static const order = [user, tags, web, name];
}

/// Champs connus d'un morceau.
abstract final class Field {
  static const title = 'title', artist = 'artist', album = 'album', albumArtist = 'albumArtist';
  static const genre = 'genre', year = 'year', trackNo = 'trackNo', discNo = 'discNo', cover = 'cover';
  static const recording = 'recordingId', release = 'releaseId', group = 'releaseGroupId';

  /// Vaut « 1 » quand l'identification n'est pas certaine.
  static const doubt = 'doubt';
  static const instrumental = 'instrumental';
  static const offset = 'offset', favorite = 'favorite', deleted = 'deleted';
}

/// Provenances des paroles.
abstract final class LyricSource {
  static const user = 'user', file = 'file', embedded = 'embedded', lrclib = 'lrclib';
  static const aligned = 'aligned', whisper = 'whisper';
}

extension TrackInfo on Track {
  Duration get duration => Duration(milliseconds: durationMs);
  String get by => artist ?? 'Artiste inconnu';
  bool get isFavorite => favoriteAt != null;
  bool get isDeleted => deletedAt != null;
  bool get isLossless => ext == 'flac';
  bool get hasSyncedLyrics => lyrics == LyricsState.synced || lyrics == LyricsState.draft;
}

class Album {
  Album({required this.key, required this.title, required this.artist, required this.tracks});

  final String key, title, artist;
  final List<Track> tracks;

  late final int? year = tracks.map((t) => t.year).whereType<int>().fold<int?>(null, (a, b) => a == null || b < a ? b : a);
  late final String? cover = tracks.map((t) => t.cover).whereType<String>().firstOrNull;
  late final Duration duration = tracks.fold(Duration.zero, (d, t) => d + t.duration);
  late final int addedAt = tracks.fold(0, (a, t) => t.addedAt > a ? t.addedAt : a);
}

class Artist {
  Artist({required this.key, required this.name, required this.tracks});

  final String key, name;
  final List<Track> tracks;

  late final String? cover = tracks.map((t) => t.cover).whereType<String>().firstOrNull;
}

class PlaylistView {
  PlaylistView(this.info, this.entries, this.tracks);

  final Playlist info;

  /// Places de la playlist, dans l'ordre. `tracks[i]` va avec `entries[i]`.
  final List<PlaylistEntry> entries;
  final List<Track> tracks;

  String get id => info.id;
  String get name => info.name;
  late final Duration duration = tracks.fold(Duration.zero, (d, t) => d + t.duration);

  /// Jusqu'à quatre pochettes différentes, pour la mosaïque.
  late final List<String> covers = {for (final t in tracks) ?t.cover}.take(4).toList();
}

enum TrackSort { added, title, artist, album, duration, plays }

class LyricHit {
  const LyricHit(this.track, this.line);

  final Track track;
  final String line;
}

/// Paroles retenues pour un morceau.
class LyricsChoice {
  const LyricsChoice(this.lyrics, this.source, this.state);

  static const none = LyricsChoice(Lyrics.empty, null, LyricsState.none);

  final Lyrics lyrics;
  final String? source;
  final LyricsState state;
}

/// Ce que l'import a appris d'un fichier.
class NewTrack {
  const NewTrack({
    required this.id,
    required this.ext,
    required this.size,
    required this.name,
    required this.tags,
    this.cover,
    this.lrc,
  });

  final String id, ext, name;
  final int size;
  final AudioTags tags;
  final String? cover;

  /// Contenu du fichier `.lrc` fourni avec le morceau.
  final String? lrc;
}

class Library extends ChangeNotifier {
  Library(this.db, this.paths, {required this.device, String? clock, int Function()? now})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
        _clock = HlcClock(device, now: now, last: clock);

  /// Ouvre la bibliothèque et donne un identifiant à l'appareil la première fois.
  static Future<Library> open(AppDatabase db, AppPaths paths, {int Function()? now}) async {
    final rows = {for (final s in await db.select(db.settings).get()) s.name: s.value};
    var device = rows['appareil'];
    if (device == null) {
      device = randomId(4);
      await db.into(db.settings).insertOnConflictUpdate(Setting(name: 'appareil', value: device));
    }
    final library = Library(db, paths, device: device, clock: rows['horloge'], now: now);
    await library._load();
    return library;
  }

  final AppDatabase db;
  final AppPaths paths;
  final String device;
  final HlcClock _clock;
  final int Function() _now;

  final Map<String, Track> _all = {};
  final Map<String, Playlist> _lists = {};
  final Map<String, List<PlaylistEntry>> _entries = {};

  List<Track>? _live;
  List<Album>? _albums;
  List<Artist>? _artists;
  List<PlaylistView>? _views;
  final Map<String, Album> _albumOf = {};

  /// Change à chaque nouveau travail automatique à faire.
  final ValueNotifier<int> work = ValueNotifier(0);

  Future<void> _load() async {
    for (final t in await db.select(db.tracks).get()) {
      _all[t.id] = t;
    }
    for (final l in await db.select(db.playlists).get()) {
      _lists[l.id] = l;
    }
    for (final e in await db.select(db.playlistEntries).get()) {
      if (!e.removed) (_entries[e.playlistId] ??= []).add(e);
    }
    for (final l in _entries.values) {
      l.sort(_byRank);
    }
  }

  static int _byRank(PlaylistEntry a, PlaylistEntry b) {
    final c = a.rank.compareTo(b.rank);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  Timer? _soon;
  final Stopwatch _told = Stopwatch();

  /// Prévient l'affichage. Ce qui se fait tout seul ([later]) est regroupé :
  /// dans une grande bibliothèque, tout reclasser à chaque morceau ajouté
  /// prendrait plus de temps que l'ajout lui-même.
  void _touch({bool later = false}) {
    _live = null;
    _albums = null;
    _artists = null;
    _views = null;
    _albumOf.clear();
    final pause = Duration(milliseconds: _all.length < 300 ? 0 : math.min(_all.length, 2000));
    if (later && _told.isRunning && _told.elapsed < pause) {
      _soon ??= Timer(pause - _told.elapsed, _tell);
    } else {
      _tell();
    }
  }

  void _tell() {
    _soon?.cancel();
    _soon = null;
    _told
      ..reset()
      ..start();
    notifyListeners();
  }

  @override
  void dispose() {
    _soon?.cancel();
    super.dispose();
  }

  Future<void> _reload(Iterable<String> ids, {bool later = false}) async {
    final wanted = ids.toSet().toList();
    for (var i = 0; i < wanted.length; i += 500) {
      final part = wanted.sublist(i, i + 500 > wanted.length ? wanted.length : i + 500);
      final rows = await (db.select(db.tracks)..where((t) => t.id.isIn(part))).get();
      final seen = <String>{};
      for (final t in rows) {
        _all[t.id] = t;
        seen.add(t.id);
      }
      for (final id in part) {
        if (!seen.contains(id)) _all.remove(id);
      }
    }
    _touch(later: later);
  }

  // --- Lecture ---------------------------------------------------------------

  /// Morceaux présents, du plus récent au plus ancien.
  List<Track> get tracks => _live ??= (_all.values.where((t) => !t.isDeleted).toList()
    ..sort((a, b) {
      final c = b.addedAt.compareTo(a.addedAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    }));

  Track? track(String id) => _all[id];
  bool has(String id) => _all[id] != null && !_all[id]!.isDeleted;
  List<Track> pick(Iterable<String> ids) => [for (final id in ids) if (has(id)) _all[id]!];

  List<Track> get trash =>
      _all.values.where((t) => t.isDeleted).toList()..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));

  List<Track> get favorites =>
      tracks.where((t) => t.isFavorite).toList()..sort((a, b) => b.favoriteAt!.compareTo(a.favoriteAt!));

  /// Écoutés récemment, le dernier en premier.
  List<Track> get recent =>
      tracks.where((t) => t.lastPlayedAt != null).toList()..sort((a, b) => b.lastPlayedAt!.compareTo(a.lastPlayedAt!));

  List<Track> get mostPlayed => tracks.where((t) => t.plays > 0).toList()
    ..sort((a, b) {
      final c = b.plays.compareTo(a.plays);
      return c != 0 ? c : (b.lastPlayedAt ?? 0).compareTo(a.lastPlayedAt ?? 0);
    });

  File? cover(String? name) => name == null ? null : paths.coverFile(name);
  File audioFile(Track t) => paths.audioFile(t.id, t.ext);

  List<Track> sorted(Iterable<Track> list, TrackSort by, {bool reversed = false}) {
    final keys = <String, String>{};
    String key(String? s) => s == null ? '\uffff' : keys[s] ??= sortKey(s);
    int text(String? a, String? b) => key(a).compareTo(key(b));
    int number(int? a, int? b) => (a ?? 9999).compareTo(b ?? 9999);
    int inAlbum(Track a, Track b) {
      var c = number(a.discNo ?? 1, b.discNo ?? 1);
      if (c == 0) c = number(a.trackNo, b.trackNo);
      return c != 0 ? c : text(a.title, b.title);
    }

    int compare(Track a, Track b) {
      switch (by) {
        case TrackSort.added:
          return b.addedAt.compareTo(a.addedAt);
        case TrackSort.title:
          return text(a.title, b.title);
        case TrackSort.artist:
          final c = text(a.artist, b.artist);
          if (c != 0) return c;
          final d = text(a.album, b.album);
          return d != 0 ? d : inAlbum(a, b);
        case TrackSort.album:
          final c = text(a.album, b.album);
          return c != 0 ? c : inAlbum(a, b);
        case TrackSort.duration:
          return a.durationMs.compareTo(b.durationMs);
        case TrackSort.plays:
          return b.plays.compareTo(a.plays);
      }
    }

    final out = list.toList()
      ..sort((a, b) {
        var c = compare(a, b);
        if (reversed) c = -c;
        if (c == 0) c = text(a.title, b.title);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return out;
  }

  List<Album> get albums => _albums ??= _groupAlbums();

  Album? albumOf(Track t) {
    albums;
    return _albumOf[t.id];
  }

  Album? album(String key) {
    for (final a in albums) {
      if (a.key == key) return a;
    }
    return null;
  }

  List<Album> _groupAlbums() {
    final byTitle = <String, List<Track>>{};
    for (final t in tracks) {
      if (t.album != null) byTitle.putIfAbsent(fold(t.album!), () => []).add(t);
    }
    final out = <Album>[];
    for (final e in byTitle.entries) {
      final groups = <String, List<Track>>{};
      for (final t in e.value) {
        groups.putIfAbsent(fold(t.albumArtist ?? mainArtist(t.by)), () => []).add(t);
      }
      // Une compilation sans « artiste de l'album » : beaucoup d'artistes,
      // et des numéros de piste qui ne se marchent pas dessus.
      final loose = [for (final t in e.value) if (t.albumArtist == null) t];
      final artists = {for (final t in loose) fold(mainArtist(t.by))};
      final places = {for (final t in loose) '${t.discNo ?? 1}/${t.trackNo}'};
      final merge = artists.length >= 3 && places.length == loose.length && loose.every((t) => t.trackNo != null);
      if (merge) {
        for (final a in artists) {
          groups[a]?.removeWhere((t) => t.albumArtist == null);
          if (groups[a]?.isEmpty ?? false) groups.remove(a);
        }
        groups['divers artistes'] = [...?groups['divers artistes'], ...loose];
      }
      for (final g in groups.entries) {
        final list = sorted(g.value, TrackSort.album);
        final first = list.first;
        final artist = merge && g.key == 'divers artistes' ? 'Divers artistes' : first.albumArtist ?? mainArtist(first.by);
        final album = Album(key: '${e.key}|${g.key}', title: _usual(list.map((t) => t.album!)), artist: artist, tracks: list);
        out.add(album);
        for (final t in list) {
          _albumOf[t.id] = album;
        }
      }
    }
    final keys = {for (final a in out) a: sortKey(a.title)};
    return out..sort((a, b) => keys[a]!.compareTo(keys[b]!));
  }

  /// Écriture la plus courante d'un même nom.
  static String _usual(Iterable<String> names) {
    final n = <String, int>{};
    for (final name in names) {
      n[name] = (n[name] ?? 0) + 1;
    }
    return n.entries.reduce((a, b) => b.value > a.value || (b.value == a.value && b.key.compareTo(a.key) < 0) ? b : a).key;
  }

  List<Artist> get artists => _artists ??= _groupArtists();

  Artist? artist(String name) {
    final key = fold(name);
    for (final a in artists) {
      if (a.key == key) return a;
    }
    return null;
  }

  List<Artist> _groupArtists() {
    final names = <String, List<String>>{};
    final lists = <String, List<Track>>{};
    for (final t in tracks) {
      if (t.artist == null) continue;
      for (final name in {...allArtists(t.artist!)}) {
        final key = fold(name);
        if (key.isEmpty) continue;
        names.putIfAbsent(key, () => []).add(name);
        lists.putIfAbsent(key, () => []).add(t);
      }
    }
    final out = [
      for (final e in lists.entries)
        Artist(key: e.key, name: _usual(names[e.key]!), tracks: sorted(e.value, TrackSort.plays)),
    ];
    final keys = {for (final a in out) a: sortKey(a.name)};
    return out..sort((a, b) => keys[a]!.compareTo(keys[b]!));
  }

  // --- Recherche -------------------------------------------------------------

  List<Track> search(String query) {
    final q = fold(query);
    if (q.isEmpty) return const [];
    int score(Track t) {
      final title = fold(t.title);
      if (title == q) return 0;
      if (title.startsWith(q)) return 1;
      if (title.contains(q)) return 2;
      return t.artist != null && fold(t.artist!).startsWith(q) ? 3 : 4;
    }

    final hits = [for (final t in tracks) if (containsWords(t.search, q)) (score(t), t)];
    hits.sort((a, b) {
      var c = a.$1.compareTo(b.$1);
      if (c == 0) c = b.$2.plays.compareTo(a.$2.plays);
      return c != 0 ? c : compareNames(a.$2.title, b.$2.title);
    });
    return [for (final h in hits) h.$2];
  }

  /// Morceaux dont les paroles contiennent la phrase, avec la ligne trouvée.
  Future<List<LyricHit>> searchLyrics(String query, {int limit = 40}) async {
    final q = fold(query);
    if (q.length < 3) return const [];
    final pattern = '%${q.replaceAll('%', '').replaceAll('_', '')}%';
    final rows = await (db.select(db.lyricTexts)..where((l) => l.search.like(pattern))).get();
    final out = <LyricHit>[];
    final seen = <String>{};
    for (final r in rows) {
      final t = _all[r.trackId];
      if (t == null || t.isDeleted || !seen.add(t.id)) continue;
      final lines = parseLyrics(r.body).lines;
      final line = lines.where((l) => fold(l.text).contains(q)).firstOrNull;
      // La phrase peut courir sur deux lignes : on montre alors la première.
      final first = line ?? _acrossLines(lines, q);
      if (first != null) out.add(LyricHit(t, first.text));
      if (out.length >= limit) break;
    }
    return out;
  }

  LyricLine? _acrossLines(List<LyricLine> lines, String q) {
    for (var i = 0; i + 1 < lines.length; i++) {
      if ('${fold(lines[i].text)} ${fold(lines[i + 1].text)}'.contains(q)) return lines[i];
    }
    return null;
  }

  // --- Ajout -----------------------------------------------------------------

  Future<Track> add(NewTrack n) async {
    final t = n.tags;
    final guess = guessFromName(n.name);
    final title = _real(t.title, _emptyTitle), artist = _real(t.artist, _emptyName);
    final album = _real(t.album, _emptyName);
    final id = n.id;
    final synced = (n.lrc != null && parseLyrics(n.lrc!).synced) || (t.lyrics != null && parseLyrics(t.lyrics!).synced);
    await db.transaction(() async {
      await db.into(db.tracks).insertOnConflictUpdate(TracksCompanion.insert(
            id: id,
            ext: n.ext,
            size: n.size,
            originalName: n.name,
            addedAt: _now(),
            addedBy: device,
            title: guess.title,
            durationMs: Value(t.duration.inMilliseconds),
            bitrate: Value(t.bitrate),
            sampleRate: Value(t.sampleRate),
            gain: Value(t.gain),
          ));
      await _writeFacts(id, Source.tags, {
        Field.title: title,
        Field.artist: artist,
        Field.album: album,
        Field.albumArtist: _real(t.albumArtist, _emptyName),
        Field.genre: t.genre,
        Field.year: t.year?.toString(),
        Field.trackNo: t.trackNo?.toString(),
        Field.discNo: t.discNo?.toString(),
        Field.cover: n.cover,
        Field.recording: t.recordingId,
        Field.release: t.releaseId,
      });
      await _writeFacts(id, Source.name, {
        Field.title: guess.title,
        // Un nom de fichier n'est cru que s'il manque vraiment l'artiste.
        Field.artist: guess.artist,
        Field.trackNo: guess.trackNo?.toString(),
      });
      if (n.lrc != null) await _writeLyrics(id, LyricSource.file, n.lrc!);
      if (t.lyrics != null) await _writeLyrics(id, LyricSource.embedded, t.lyrics!);
      await _schedule(id, {
        if (title == null || artist == null) TaskKind.infos,
        if (n.cover == null || album == null) TaskKind.cover,
        if (!synced) TaskKind.lyrics,
        if (t.gain == null) TaskKind.loudness,
      });
      await _resolve(id);
      await _saveClock();
    });
    await _reload([id], later: true);
    work.value++;
    return _all[id]!;
  }

  static final _emptyName = RegExp(
    r'^(unknown( artist| album)?|artiste inconnu|album inconnu|inconnu|<unknown>|untitled( album)?|n/?a|no artist)$',
    caseSensitive: false,
  );
  static final _emptyTitle = RegExp(
    r'^((audio ?)?(track|piste|titre|plage)[ _-]*\d+|unknown( title)?|titre inconnu|sans titre|untitled|<unknown>)$',
    caseSensitive: false,
  );

  static String? _real(String? s, RegExp empty) => s == null || empty.hasMatch(s) ? null : s;

  // --- Informations ----------------------------------------------------------

  Future<void> _writeFacts(String id, String source, Map<String, String?> values) async {
    for (final e in values.entries) {
      if (e.value == null && source != Source.user) continue;
      // `Value(null)` et non `null` : sinon l'ancienne valeur resterait en place.
      await db.into(db.facts).insertOnConflictUpdate(
            FactsCompanion.insert(trackId: id, field: e.key, source: source, value: Value(e.value), stamp: _clock.next()),
          );
    }
  }

  Future<void> _saveClock() async {
    await db.into(db.settings).insertOnConflictUpdate(Setting(name: 'horloge', value: _clock.next()));
  }

  /// Enregistre des valeurs pour des morceaux, puis recalcule ce qui s'affiche.
  Future<void> setFacts(Iterable<String> ids, String source, Map<String, String?> values) async {
    final list = ids.where(_all.containsKey).toList();
    if (list.isEmpty) return;
    await db.transaction(() async {
      for (final id in list) {
        await _writeFacts(id, source, values);
        await _resolve(id);
      }
      await _saveClock();
    });
    await _reload(list, later: source != Source.user);
  }

  /// Corrige des informations à la main. Une valeur vide efface le champ, une
  /// valeur `null` rend la valeur trouvée automatiquement.
  Future<void> edit(Iterable<String> ids, Map<String, String?> values) async {
    final list = ids.toList();
    final before = {for (final t in pick(list)) t.id: '${t.title}\n${t.artist}'};
    await setFacts(list, Source.user, {...values, Field.doubt: '0'});
    // Un nouveau titre ou un nouvel artiste peut débloquer pochette et paroles.
    for (final t in pick(list)) {
      if (before[t.id] == '${t.title}\n${t.artist}') continue;
      await schedule([t.id], {
        if (t.cover == null) TaskKind.cover,
        if (!t.hasSyncedLyrics) TaskKind.lyrics,
      });
    }
  }

  /// Valeurs trouvées, par champ puis par provenance.
  Future<Map<String, Map<String, String?>>> facts(String id) async {
    final out = <String, Map<String, String?>>{};
    for (final f in await (db.select(db.facts)..where((f) => f.trackId.equals(id))).get()) {
      (out[f.field] ??= {})[f.source] = f.value;
    }
    return out;
  }

  Future<void> _resolve(String id) async {
    final all = await facts(id);
    String? best(String field) {
      for (final s in Source.order) {
        final v = all[field]?[s];
        if (v != null) return v.isEmpty ? null : v;
      }
      return null;
    }

    int? number(String field) => int.tryParse(best(field) ?? '');
    final row = await (db.select(db.tracks)..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    final title = best(Field.title) ?? guessFromName(row.originalName).title;
    final artist = best(Field.artist), album = best(Field.album), albumArtist = best(Field.albumArtist);
    final genre = best(Field.genre);
    final texts = await (db.select(db.lyricTexts)..where((l) => l.trackId.equals(id))).get();
    final lyrics = _best(texts, best(Field.instrumental) == '1');
    await (db.update(db.tracks)..where((t) => t.id.equals(id))).write(TracksCompanion(
      title: Value(title),
      artist: Value(artist),
      album: Value(album),
      albumArtist: Value(albumArtist),
      genre: Value(genre),
      year: Value(number(Field.year)),
      trackNo: Value(number(Field.trackNo)),
      discNo: Value(number(Field.discNo)),
      cover: Value(best(Field.cover)),
      offsetMs: Value(number(Field.offset) ?? 0),
      favoriteAt: Value(number(Field.favorite)),
      deletedAt: Value(number(Field.deleted)),
      toCheck: Value(best(Field.doubt) == '1'),
      lyrics: Value(lyrics.state),
      search: Value(fold([title, ?artist, ?album, ?albumArtist, ?genre].join(' '))),
    ));
  }

  Future<void> favorite(Iterable<String> ids, bool on) =>
      setFacts(ids, Source.user, {Field.favorite: on ? '${_now()}' : ''});

  /// Correction de volume calculée. La durée lue en entier remplace celle qui
  /// n'était qu'estimée, si elles diffèrent vraiment.
  Future<void> setGain(String id, double? gain, {Duration? duration}) async {
    final known = _all[id]?.duration ?? Duration.zero;
    final better = duration != null && duration > Duration.zero && (duration - known).inMilliseconds.abs() > 700;
    if (gain == null && !better) return;
    await (db.update(db.tracks)..where((t) => t.id.equals(id))).write(TracksCompanion(
      gain: gain == null ? const Value.absent() : Value(gain),
      durationMs: better ? Value(duration.inMilliseconds) : const Value.absent(),
    ));
    await _reload([id], later: true);
  }

  /// Range une image et rend son nom. Deux images identiques n'en font qu'une.
  Future<String?> storeCover(Uint8List data, String hash) async {
    final ext = imageExtension(data);
    if (ext == null) return null;
    final name = '$hash.$ext', file = paths.coverFile(name);
    if (!file.existsSync() || file.lengthSync() != data.length) {
      final part = File('${file.path}.part');
      await part.writeAsBytes(data, flush: true);
      await part.rename(file.path);
    }
    return name;
  }

  // --- Paroles ---------------------------------------------------------------

  Future<void> _writeLyrics(String id, String source, String body) async {
    final parsed = parseLyrics(body);
    await db.into(db.lyricTexts).insertOnConflictUpdate(LyricText(
          trackId: id,
          source: source,
          synced: parsed.synced,
          body: body,
          search: fold(parsed.plainText),
          stamp: _clock.next(),
        ));
  }

  Future<void> setLyrics(String id, String source, String body) async {
    await db.transaction(() async {
      await _writeLyrics(id, source, body);
      await _resolve(id);
      await _saveClock();
    });
    await _reload([id], later: source != LyricSource.user);
  }

  Future<void> removeLyrics(String id, String source) async {
    await db.transaction(() async {
      await (db.delete(db.lyricTexts)..where((l) => l.trackId.equals(id) & l.source.equals(source))).go();
      await _resolve(id);
    });
    await _reload([id]);
  }

  Future<LyricsChoice> lyricsOf(String id) async {
    final texts = await (db.select(db.lyricTexts)..where((l) => l.trackId.equals(id))).get();
    return _best(texts, _all[id]?.lyrics == LyricsState.instrumental);
  }

  /// Ordre voulu : corrigées à la main, fichier `.lrc`, puis ce qui est calé,
  /// puis le texte simple, et une transcription en dernier.
  static LyricsChoice _best(List<LyricText> texts, bool instrumental) {
    int rank(LyricText t) => switch ((t.source, t.synced)) {
          (LyricSource.user, _) => 0,
          (LyricSource.file, true) => 1,
          (LyricSource.embedded, true) => 2,
          (LyricSource.lrclib, true) => 3,
          (LyricSource.aligned, _) => 4,
          (LyricSource.file, _) => 5,
          (LyricSource.embedded, _) => 6,
          (LyricSource.lrclib, _) => 7,
          _ => 8,
        };
    LyricText? best;
    for (final t in texts) {
      if (t.search.isEmpty && t.source != LyricSource.user) continue;
      if (best == null || rank(t) < rank(best)) best = t;
    }
    if (best == null || best.search.isEmpty) {
      return instrumental ? const LyricsChoice(Lyrics.empty, LyricSource.lrclib, LyricsState.instrumental) : LyricsChoice.none;
    }
    final state = best.source == LyricSource.whisper
        ? LyricsState.draft
        : best.synced
            ? LyricsState.synced
            : LyricsState.plain;
    return LyricsChoice(parseLyrics(best.body), best.source, state);
  }

  // --- Travail automatique ---------------------------------------------------

  Future<void> _schedule(String id, Set<TaskKind> kinds) async {
    for (final k in kinds) {
      await db.into(db.trackTasks).insertOnConflictUpdate(
            TrackTasksCompanion.insert(trackId: id, kind: k, state: TaskState.pending, attempts: const Value(0), notBefore: const Value(0), detail: const Value(null)),
          );
    }
  }

  Future<void> schedule(Iterable<String> ids, Set<TaskKind> kinds) async {
    if (kinds.isEmpty) return;
    await db.transaction(() async {
      for (final id in ids) {
        await _schedule(id, kinds);
      }
    });
    work.value++;
  }

  /// Prochain travail prêt, les infos d'abord : pochette et paroles en dépendent.
  /// Avec [infosFirst], même une file qui ne s'occupe pas des infos les attend.
  Future<TrackTask?> nextTask(Set<TaskKind> kinds, {bool infosFirst = false}) async {
    if (kinds.isEmpty) return null;
    final now = _now();
    final rows = await (db.select(db.trackTasks)
          ..where((t) =>
              t.kind.isIn([for (final k in kinds) k.index]) &
              t.state.isIn([TaskState.pending.index, TaskState.running.index]) &
              t.notBefore.isSmallerOrEqualValue(now))
          ..orderBy([(t) => OrderingTerm(expression: t.attempts), (t) => OrderingTerm(expression: t.kind)]))
        .get();
    // Tant que les infos d'un morceau ne sont pas connues, le reste attend.
    final open = await (db.select(db.trackTasks)
          ..where((t) => t.kind.equalsValue(TaskKind.infos) & t.state.equalsValue(TaskState.pending)))
        .get();
    final unknown = infosFirst || kinds.contains(TaskKind.infos) ? {for (final t in open) t.trackId} : const <String>{};
    for (final t in rows) {
      if (!has(t.trackId)) continue;
      if (t.kind != TaskKind.infos && t.kind != TaskKind.loudness && unknown.contains(t.trackId)) continue;
      return t;
    }
    return null;
  }

  Future<void> finishTask(TrackTask t, TaskState state, {String? detail, Duration? retry}) async {
    await (db.update(db.trackTasks)..where((x) => x.trackId.equals(t.trackId) & x.kind.equalsValue(t.kind))).write(
      TrackTasksCompanion(
        state: Value(state),
        attempts: Value(t.attempts + 1),
        notBefore: Value(retry == null ? 0 : _now() + retry.inMilliseconds),
        detail: Value(detail),
      ),
    );
  }

  /// Nombre de travaux restants, par sorte.
  Future<Map<TaskKind, int>> pendingTasks() async {
    final n = db.trackTasks.trackId.count();
    final q = db.selectOnly(db.trackTasks)
      ..addColumns([db.trackTasks.kind, n])
      ..where(db.trackTasks.state.equalsValue(TaskState.pending))
      ..groupBy([db.trackTasks.kind]);
    return {
      for (final r in await q.get()) TaskKind.values[r.read(db.trackTasks.kind)!]: r.read(n)!,
    };
  }

  /// Heure du prochain essai, quand tout ce qui reste attend.
  Future<int?> nextRetry([Set<TaskKind>? kinds]) async {
    final soonest = db.trackTasks.notBefore.min();
    final q = db.selectOnly(db.trackTasks)
      ..addColumns([soonest])
      ..where(db.trackTasks.state.equalsValue(TaskState.pending) &
          (kinds == null ? const Constant(true) : db.trackTasks.kind.isIn([for (final k in kinds) k.index])));
    return (await q.getSingle()).read(soonest);
  }

  Future<List<TrackTask>> tasksOf(String id) =>
      (db.select(db.trackTasks)..where((t) => t.trackId.equals(id))).get();

  // --- Réponses gardées ------------------------------------------------------

  Future<WebAnswer?> cached(String key) =>
      (db.select(db.webAnswers)..where((w) => w.key.equals(key))).getSingleOrNull();

  Future<void> remember(String key, int status, String body) =>
      db.into(db.webAnswers).insertOnConflictUpdate(WebAnswer(key: key, status: status, body: body, at: _now()));

  // --- Corbeille -------------------------------------------------------------

  static const trashDays = 30;

  Future<void> discard(Iterable<String> ids) => setFacts(ids, Source.user, {Field.deleted: '${_now()}'});

  Future<void> restore(Iterable<String> ids) => setFacts(ids, Source.user, {Field.deleted: ''});

  /// Efface pour de bon : la copie de l'appli disparaît, jamais le fichier
  /// d'origine. Une trace reste, pour ne pas voir le morceau revenir.
  Future<void> purge(Iterable<String> ids) async {
    final gone = [for (final id in ids) ?_all[id]];
    if (gone.isEmpty) return;
    await db.transaction(() async {
      for (final t in gone) {
        await (db.delete(db.tracks)..where((x) => x.id.equals(t.id))).go();
        await (db.delete(db.lyricTexts)..where((x) => x.trackId.equals(t.id))).go();
        await (db.delete(db.trackTasks)..where((x) => x.trackId.equals(t.id))).go();
        await (db.delete(db.facts)..where((x) => x.trackId.equals(t.id) & x.field.equals(Field.deleted).not())).go();
        await (db.update(db.playlistEntries)..where((x) => x.trackId.equals(t.id)))
            .write(PlaylistEntriesCompanion(removed: const Value(true), stamp: Value(_clock.next())));
      }
      await _saveClock();
    });
    for (final l in _entries.values) {
      l.removeWhere((e) => gone.any((t) => t.id == e.trackId));
    }
    await _reload(gone.map((t) => t.id));
    final used = {for (final t in _all.values) ?t.cover};
    for (final t in gone) {
      for (final f in [paths.audioFile(t.id, t.ext), if (t.cover != null && !used.contains(t.cover)) paths.coverFile(t.cover!)]) {
        try {
          if (f.existsSync()) f.deleteSync();
        } on FileSystemException {
          // Fichier encore ouvert : il sera repris au prochain ménage.
        }
      }
    }
  }

  /// Vide de la corbeille ce qui y est depuis plus de trente jours.
  Future<void> cleanTrash() {
    final limit = _now() - const Duration(days: trashDays).inMilliseconds;
    return purge([for (final t in trash) if (t.deletedAt! < limit) t.id]);
  }

  // --- Playlists -------------------------------------------------------------

  /// Playlists, la dernière modifiée en premier.
  List<PlaylistView> get playlists => _views ??= [
        for (final l in _lists.values.where((l) => !l.removed).toList()..sort((a, b) => b.changedAt.compareTo(a.changedAt)))
          _view(l),
      ];

  PlaylistView _view(Playlist l) {
    final entries = [for (final e in _entries[l.id] ?? const <PlaylistEntry>[]) if (has(e.trackId)) e];
    return PlaylistView(l, entries, [for (final e in entries) _all[e.trackId]!]);
  }

  PlaylistView? playlist(String id) {
    for (final v in playlists) {
      if (v.id == id) return v;
    }
    return null;
  }

  Future<void> _savePlaylist(Playlist l) async {
    await db.into(db.playlists).insertOnConflictUpdate(l);
    _lists[l.id] = l;
  }

  Future<String> createPlaylist(String name, [List<String> trackIds = const []]) async {
    final id = randomId(), now = _now();
    await _savePlaylist(Playlist(id: id, name: name, createdAt: now, changedAt: now, stamp: _clock.next(), removed: false));
    if (trackIds.isNotEmpty) {
      await addToPlaylist(id, trackIds);
    } else {
      await _saveClock();
      _touch();
    }
    return id;
  }

  Future<void> _change(String id, {String? name, bool? removed}) async {
    final l = _lists[id];
    if (l == null) return;
    await _savePlaylist(l.copyWith(name: name, removed: removed, changedAt: _now(), stamp: _clock.next()));
    await _saveClock();
    _touch();
  }

  Future<void> renamePlaylist(String id, String name) => _change(id, name: name);
  Future<void> removePlaylist(String id) => _change(id, removed: true);
  Future<void> restorePlaylist(String id) => _change(id, removed: false);

  /// Ajoute à la fin. Les morceaux déjà présents sont laissés de côté, sauf
  /// avec [again]. Rend le nombre d'ajouts.
  Future<int> addToPlaylist(String id, List<String> trackIds, {bool again = false}) async {
    if (!_lists.containsKey(id)) return 0;
    final list = _entries[id] ??= [];
    final there = {for (final e in list) e.trackId};
    final wanted = [for (final t in trackIds) if (_all.containsKey(t) && (again || there.add(t))) t];
    if (wanted.isEmpty) return 0;
    final ranks = ranksAfter(list.isEmpty ? null : list.last.rank, wanted.length);
    final now = _now();
    final made = [
      for (var i = 0; i < wanted.length; i++)
        PlaylistEntry(id: randomId(), playlistId: id, trackId: wanted[i], rank: ranks[i], addedAt: now, stamp: _clock.next(), removed: false),
    ];
    await db.batch((b) => b.insertAll(db.playlistEntries, made));
    list.addAll(made);
    await _change(id);
    return made.length;
  }

  Future<void> removeFromPlaylist(String id, Iterable<String> entryIds) async {
    final gone = entryIds.toSet();
    await db.transaction(() async {
      for (final e in gone) {
        await (db.update(db.playlistEntries)..where((x) => x.id.equals(e)))
            .write(PlaylistEntriesCompanion(removed: const Value(true), stamp: Value(_clock.next())));
      }
    });
    _entries[id]?.removeWhere((e) => gone.contains(e.id));
    await _change(id);
  }

  /// Annule un retrait : les morceaux reprennent leur place.
  Future<void> restoreEntries(String id, List<PlaylistEntry> entries) async {
    final back = [for (final e in entries) e.copyWith(removed: false, stamp: _clock.next())];
    await db.batch((b) => b.insertAllOnConflictUpdate(db.playlistEntries, back));
    final ids = {for (final e in back) e.id};
    (_entries[id] ??= [])
      ..removeWhere((e) => ids.contains(e.id))
      ..addAll(back)
      ..sort(_byRank);
    await _change(id);
  }

  /// Déplace la place [from] vers [to], toutes deux comptées dans la liste
  /// affichée.
  Future<void> moveInPlaylist(String id, int from, int to) async {
    final view = playlist(id);
    if (view == null || from == to || from < 0 || from >= view.entries.length) return;
    final shown = [...view.entries];
    final e = shown.removeAt(from);
    final at = to.clamp(0, shown.length);
    // Les voisins sont pris dans la liste complète : un morceau à la corbeille
    // garde sa place.
    final all = _entries[id]!..remove(e);
    final before = at == 0 ? null : shown[at - 1];
    final i = before == null ? 0 : all.indexOf(before) + 1;
    final rank = rankBetween(i == 0 ? null : all[i - 1].rank, i == all.length ? null : all[i].rank);
    final moved = e.copyWith(rank: rank, stamp: _clock.next());
    all.insert(i, moved);
    await db.into(db.playlistEntries).insertOnConflictUpdate(moved);
    await _change(id);
  }

  // --- Historique ------------------------------------------------------------

  /// Note une écoute et rend son identifiant, pour en compléter la durée.
  Future<String?> addPlay(String trackId, int at, Duration listened) async {
    final t = _all[trackId];
    if (t == null) return null;
    final id = randomId();
    await db.transaction(() async {
      await db.into(db.plays).insert(Play(id: id, trackId: trackId, at: at, listenedMs: listened.inMilliseconds, device: device));
      await (db.update(db.tracks)..where((x) => x.id.equals(trackId)))
          .write(TracksCompanion(plays: Value(t.plays + 1), lastPlayedAt: Value(at)));
    });
    await _reload([trackId]);
    return id;
  }

  Future<void> extendPlay(String playId, Duration listened) =>
      (db.update(db.plays)..where((p) => p.id.equals(playId))).write(PlaysCompanion(listenedMs: Value(listened.inMilliseconds)));

  Future<List<Play>> history({int limit = 300}) => (db.select(db.plays)
        ..orderBy([(p) => OrderingTerm.desc(p.at)])
        ..limit(limit))
      .get();

  Future<List<Play>> playsBetween(int from, int to) => (db.select(db.plays)
        ..where((p) => p.at.isBiggerOrEqualValue(from) & p.at.isSmallerThanValue(to)))
      .get();

  Future<void> clearHistory() async {
    await db.transaction(() async {
      await db.delete(db.plays).go();
      await db.update(db.tracks).write(const TracksCompanion(plays: Value(0), lastPlayedAt: Value(null)));
    });
    await _reload(_all.keys.toList());
  }
}
