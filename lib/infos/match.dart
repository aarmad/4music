/// Comparaison de titres et d'artistes écrits différemment d'un service à
/// l'autre.
library;

import 'dart:math' as math;

import '../core/text.dart';

final _brackets = RegExp(r'\s*[\(\[]([^\)\]]*)[\)\]]');
final _tail = RegExp(
  r'\s+-\s+(?:(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?(?:\s+\d{4})?(?:\s+version)?|(?:\d{4}\s+)?remix(?:ed)?|mono|stereo|single version|album version|radio edit|bonus track|version originale).*$',
  caseSensitive: false,
);
final _dropped = RegExp(
  r'^(?:.*\b)?(?:remaster(?:ed)?|remasteris[ée]e?|feat\.?|ft\.?|featuring|with|avec|explicit|clean|album version|single version|version album|original mix|bonus track|mono|stereo|deluxe|hq|hd|official.*|clip.*|audio|lyrics?|paroles)\b.*$',
  caseSensitive: false,
);

/// Titre à chercher : sans « (Remastered 2011) » ni « (feat. X) », mais avec
/// « (Live) » ou « (Acoustic) », qui désignent un autre enregistrement.
String plainTitle(String title) {
  var t = title.replaceFirst(_tail, '');
  t = t.replaceAllMapped(_brackets, (m) => _dropped.hasMatch(m[1]!.trim()) ? '' : m[0]!);
  t = clean(mainArtist(t)) ?? '';
  return t.isEmpty ? title : t;
}

final _noise = RegExp(
  r'\s*(?:[\(\[]\s*(?:(?:original )?(?:album|lp) version|version album|original (?:mix|version)|explicit|clean)\s*[\)\]]|\s-\s+(?:album version|original mix))\s*$',
  caseSensitive: false,
);

/// Titre à afficher : sans « (album version) », qui n'apprend rien.
String tidyTitle(String title) {
  final t = title.replaceFirst(_noise, '').trim();
  return t.isEmpty ? title : t;
}

/// Ressemblance de deux textes, de 0 à 1.
double likeness(String a, String b) {
  final x = fold(a), y = fold(b);
  if (x.isEmpty || y.isEmpty) return 0;
  if (x == y) return 1;
  // « Beyoncé » et « Beyonce », « AC/DC » et « ACDC » ne diffèrent que par la forme.
  final tight = x.replaceAll(' ', ''), other = y.replaceAll(' ', '');
  if (tight == other) return .98;
  final longest = math.max(tight.length, other.length);
  return 1 - _distance(tight, other) / longest;
}

/// Ressemblance de deux titres, sans tenir compte des mentions annexes.
double titleLikeness(String a, String b) => math.max(likeness(a, b), likeness(plainTitle(a), plainTitle(b)) * .99);

/// Ressemblance d'artistes : un nom commun aux deux suffit presque.
double artistLikeness(String a, String b) {
  var best = math.max(likeness(sortKey(a), sortKey(b)), 0.0);
  for (final x in _names(a)) {
    for (final y in _names(b)) {
      best = math.max(best, likeness(sortKey(x), sortKey(y)) * .96);
    }
  }
  return best;
}

final _and = RegExp(r'\s*(?:,|&|\+|;|\s/\s|\bet\b|\band\b|\bx\b|\bvs\.?)\s*', caseSensitive: false);

Set<String> _names(String artist) => {
      ...allArtists(artist),
      for (final a in allArtists(artist))
        for (final part in a.split(_and))
          if (part.trim().length > 1) part.trim(),
    };

final _kinds = {
  'live': RegExp(r'\b(live|concert|en direct|unplugged)\b'),
  'remix': RegExp(r'\b(remix|mix|rework|edit|bootleg|mashup)\b'),
  'acoustique': RegExp(r'\b(acoustic|acoustique|piano version|stripped)\b'),
  'instrumental': RegExp(r'\b(instrumental|karaoke|backing track|a ?cappella|acapella)\b'),
  'demo': RegExp(r'\b(demo|rehearsal|outtake|early version|take \d+)\b'),
  'reprise': RegExp(r'\b(cover|tribute|made famous|in the style of|8 ?bit|lullaby)\b'),
};

/// Sortes d'enregistrement citées par un texte : concert, remix, démo…
Set<String> recordingKinds(String text) {
  final f = fold(text);
  return {for (final e in _kinds.entries) if (e.value.hasMatch(f)) e.key};
}

int _distance(String a, String b) {
  if (a.length > 160 || b.length > 160) return math.max(a.length, b.length);
  var row = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 0; i < a.length; i++) {
    final next = List<int>.filled(b.length + 1, i + 1);
    for (var j = 0; j < b.length; j++) {
      next[j + 1] = math.min(math.min(next[j], row[j + 1]) + 1, row[j] + (a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1));
    }
    row = next;
  }
  return row[b.length];
}
