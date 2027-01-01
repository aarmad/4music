/// Mix automatiques, morceaux proches et statistiques d'écoute. Tout se calcule
/// sur l'appareil, à partir de ce qui a été écouté.
library;

import 'dart:math' as math;

import '../core/text.dart';
import 'database.dart';
import 'library.dart';

class Mix {
  const Mix(this.id, this.title, this.subtitle, this.tracks);

  final String id, title, subtitle;
  final List<Track> tracks;

  /// Jusqu'à quatre pochettes différentes.
  List<String> get covers => {for (final t in tracks) ?t.cover}.take(4).toList();
}

const _day = 24 * 3600 * 1000;

/// À quel point un morceau plaît : favori, écoutes, et fraîcheur.
double _taste(Track t, int now) {
  var s = 1.0 + 2 * math.log(1 + t.plays);
  if (t.isFavorite) s += 3;
  // Un ajout récent mérite d'être découvert.
  if (now - t.addedAt < 14 * _day) s += 1.5;
  final last = t.lastPlayedAt;
  if (last != null) {
    final days = (now - last) / _day;
    if (days < 1) {
      s *= .25;
    } else if (days < 3) {
      s *= .6;
    }
  }
  return s;
}

/// Tire [count] morceaux au sort, les plus aimés ayant plus de chances.
List<Track> _draw(Iterable<Track> from, int count, math.Random random, double Function(Track) weight) {
  final keyed = [
    for (final t in from) (math.pow(random.nextDouble(), 1 / math.max(.01, weight(t))).toDouble(), t),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  return _spread([for (final k in keyed.take(count)) k.$2]);
}

/// Évite deux morceaux du même artiste à la suite quand c'est possible.
List<Track> _spread(List<Track> list) {
  final rest = [...list], out = <Track>[];
  while (rest.isNotEmpty) {
    final last = out.isEmpty ? null : fold(mainArtist(out.last.by));
    var i = rest.indexWhere((t) => fold(mainArtist(t.by)) != last);
    if (i < 0) i = 0;
    out.add(rest.removeAt(i));
  }
  return out;
}

Set<String> _artistKeys(Track t) => t.artist == null ? const {} : {for (final a in allArtists(t.artist!)) fold(a)};
Set<String> _genreKeys(Track t) => {for (final g in (t.genre ?? '').split(RegExp(r'[;,/]'))) if (fold(g) case final k when k.isNotEmpty) k};

/// Morceaux proches de [seeds], pour continuer après la file.
List<Track> similar(Library library, List<Track> seeds, {required Set<String> except, int count = 20, math.Random? random, int? now}) {
  final r = random ?? math.Random();
  final at = now ?? DateTime.now().millisecondsSinceEpoch;
  final artists = {for (final s in seeds) ..._artistKeys(s)}, genres = {for (final s in seeds) ..._genreKeys(s)};
  final years = [for (final s in seeds) ?s.year];
  double closeness(Track t) {
    var s = .4;
    if (_artistKeys(t).any(artists.contains)) s += 4;
    if (_genreKeys(t).any(genres.contains)) s += 3;
    if (t.year != null && years.any((y) => (y - t.year!).abs() <= 5)) s += 1;
    return s * math.sqrt(_taste(t, at));
  }

  return _draw([for (final t in library.tracks) if (!except.contains(t.id)) t], count, r, closeness);
}

final _drawn = Expando<({int date, int amount, List<Mix> mixes})>();

/// Mix du jour. Ils changent chaque jour, mais restent les mêmes toute la
/// journée, même quand une écoute ou un cœur change les goûts. Seul un vrai
/// changement de la bibliothèque, un morceau sur dix, les fait refaire.
List<Mix> dailyMixes(Library library, {DateTime? today}) {
  final day = today ?? DateTime.now(), date = day.year * 10000 + day.month * 100 + day.day;
  final kept = _drawn[library], amount = library.tracks.length;
  if (kept != null && kept.date == date && (amount - kept.amount).abs() * 10 <= kept.amount) {
    // Mêmes morceaux, avec leurs infos à jour.
    return [
      for (final m in kept.mixes)
        if (library.pick(m.tracks.map((t) => t.id)) case final tracks when tracks.isNotEmpty) Mix(m.id, m.title, m.subtitle, tracks),
    ];
  }
  final mixes = _mixes(library, day, date);
  _drawn[library] = (date: date, amount: amount, mixes: mixes);
  return mixes;
}

List<Mix> _mixes(Library library, DateTime day, int date) {
  final now = day.millisecondsSinceEpoch;
  final all = library.tracks;
  if (all.length < 8) return const [];
  math.Random seeded(String name) => math.Random(name.codeUnits.fold<int>(date & 0xffffff, (h, c) => (h * 31 + c) & 0x3fffffff));
  final out = <Mix>[
    Mix('jour', 'Mix du jour', 'Un peu de tout', _draw(all, 40, seeded('jour'), (t) => _taste(t, now))),
  ];

  final forgotten = [
    for (final t in all)
      if ((t.plays > 0 || t.isFavorite) && now - (t.lastPlayedAt ?? t.addedAt) > 30 * _day) t,
  ];
  if (forgotten.length >= 5) {
    out.add(Mix('oublies', 'À redécouvrir', 'Pas écoutés depuis un mois', _draw(forgotten, 40, seeded('oublies'), (t) => 1 + t.plays.toDouble())));
  }
  final never = [for (final t in all) if (t.plays == 0) t];
  if (never.length >= 5 && never.length < all.length) {
    out.add(Mix('jamais', 'Jamais écoutés', count(never.length, 'titre'), _draw(never, 40, seeded('jamais'), (_) => 1)));
  }

  // Un mix pour chacun des artistes et des genres les plus écoutés.
  double weight(List<Track> l) => l.fold(0, (s, t) => s + _taste(t, now));
  final artists = [for (final a in library.artists) if (a.tracks.length >= 4) a]
    ..sort((a, b) => weight(b.tracks).compareTo(weight(a.tracks)));
  for (final a in artists.take(4)) {
    final r = seeded('artiste ${a.key}');
    final own = {for (final t in a.tracks) t.id};
    final near = similar(library, a.tracks, except: own, count: 15, random: r, now: now);
    out.add(Mix('artiste:${a.key}', 'Mix ${a.name}', 'Et des titres proches', _spread([..._draw(a.tracks, 20, r, (t) => _taste(t, now)), ...near])));
  }
  final genres = <String, (String, List<Track>)>{};
  for (final t in all) {
    for (final g in (t.genre ?? '').split(RegExp(r'[;,/]'))) {
      final name = clean(g);
      if (name == null) continue;
      genres.putIfAbsent(fold(name), () => (name, [])).$2.add(t);
    }
  }
  final big = genres.entries.where((g) => g.value.$2.length >= 6).toList()
    ..sort((a, b) => weight(b.value.$2).compareTo(weight(a.value.$2)));
  for (final g in big.take(4)) {
    out.add(Mix('genre:${g.key}', upperFirst(g.value.$1), count(g.value.$2.length, 'titre'),
        _draw(g.value.$2, 40, seeded('genre ${g.key}'), (t) => _taste(t, now))));
  }
  return out;
}

class Ranked<T> {
  const Ranked(this.item, this.plays, this.time);

  final T item;
  final int plays;
  final Duration time;
}

class Listening {
  const Listening({
    required this.time,
    required this.plays,
    required this.tracks,
    required this.artists,
    required this.albums,
    required this.perDay,
  });

  final Duration time;
  final int plays;
  final List<Ranked<Track>> tracks;
  final List<Ranked<Artist>> artists;
  final List<Ranked<Album>> albums;

  /// Temps écouté chaque jour de la période, dans l'ordre.
  final List<Duration> perDay;
}

/// Résume les écoutes depuis [from] (compris) jusqu'à [to].
Future<Listening> listening(Library library, DateTime from, DateTime to) async {
  final rows = await library.playsBetween(from.millisecondsSinceEpoch, to.millisecondsSinceEpoch);
  final start = DateTime(from.year, from.month, from.day);
  int dayOf(DateTime d) => (DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(start.year, start.month, start.day)).inHours / 24).round();
  final last = to.subtract(const Duration(milliseconds: 1));
  final perDay = List.filled(math.max(1, dayOf(last) + 1), Duration.zero);
  final tracks = <Track, (int, Duration)>{};
  final artists = <Artist, (int, Duration)>{};
  final albums = <Album, (int, Duration)>{};
  void add<T>(Map<T, (int, Duration)> map, T key, Duration d) {
    final (n, t) = map[key] ?? (0, Duration.zero);
    map[key] = (n + 1, t + d);
  }

  var total = Duration.zero;
  for (final p in rows) {
    final d = Duration(milliseconds: p.listenedMs);
    total += d;
    final day = dayOf(DateTime.fromMillisecondsSinceEpoch(p.at));
    if (day >= 0 && day < perDay.length) perDay[day] += d;
    final t = library.track(p.trackId);
    if (t == null || t.isDeleted) continue;
    add(tracks, t, d);
    final album = library.albumOf(t);
    if (album != null) add(albums, album, d);
    if (t.artist == null) continue;
    for (final name in allArtists(t.artist!)) {
      final a = library.artist(name);
      if (a != null) add(artists, a, d);
    }
  }
  List<Ranked<T>> ranked<T>(Map<T, (int, Duration)> map) => [for (final e in map.entries) Ranked(e.key, e.value.$1, e.value.$2)]
    ..sort((a, b) {
      final c = b.plays.compareTo(a.plays);
      return c != 0 ? c : b.time.compareTo(a.time);
    });
  return Listening(
    time: total,
    plays: rows.length,
    tracks: ranked(tracks),
    artists: ranked(artists),
    albums: ranked(albums),
    perDay: perDay,
  );
}
