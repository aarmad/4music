/// Mise en forme et comparaison de textes, sans dépendance à l'interface.
library;

const _folded = <String, String>{
  'a': 'àáâãäåāăąǎǟǡǻȁȃȧạảấầẩẫậắằẳẵặ',
  'ae': 'æǣǽ',
  'b': 'ƀḃḅḇ',
  'c': 'çćĉċčḉ',
  'd': 'ďđðḋḍḏḑḓ',
  'e': 'èéêëēĕėęěȅȇȩẹẻẽếềểễệ',
  'f': 'ƒḟ',
  'g': 'ĝğġģǧǵḡ',
  'h': 'ĥħȟḣḥḧḩḫ',
  'i': 'ìíîïĩīĭįıǐȉȋịỉ',
  'j': 'ĵǰ',
  'k': 'ķǩḱḳḵ',
  'l': 'ĺļľŀłḷḹḻḽ',
  'm': 'ḿṁṃ',
  'n': 'ñńņňŉǹṅṇṉṋ',
  'o': 'òóôõöøōŏőơǒǫǭǿȍȏȫȭȯȱọỏốồổỗộớờởỡợ',
  'oe': 'œ',
  'p': 'ṕṗ',
  'r': 'ŕŗřȑȓṙṛṝṟ',
  's': 'śŝşšșṡṣṥṧṩ',
  'ss': 'ß',
  't': 'ţťŧțṫṭṯṱ',
  'th': 'þ',
  'u': 'ùúûüũūŭůűųưǔǖǘǚǜȕȗụủứừửữự',
  'v': 'ṽṿ',
  'w': 'ŵẁẃẅẇẉ',
  'x': 'ẋẍ',
  'y': 'ýÿŷȳẏỳỵỷỹ',
  'z': 'źżžẑẓẕ',
};

final Map<int, String> _foldTable = {
  for (final e in _folded.entries)
    for (final r in e.value.runes) r: e.key,
};

/// Forme de recherche : minuscules, sans accents, ponctuation réduite à une
/// espace. « L'Été d'août » devient « l ete d aout ».
///
/// Les mêmes noms reviennent à chaque classement et à chaque recherche : leur
/// forme est gardée en mémoire.
String fold(String text) {
  if (text.length > 100) return _fold(text);
  final known = _memory[text];
  if (known != null) return known;
  if (_memory.length >= 30000) _memory.clear();
  return _memory[text] = _fold(text);
}

final _memory = <String, String>{};

String _fold(String text) {
  final out = StringBuffer();
  var gap = false;
  for (final rune in text.toLowerCase().runes) {
    if (rune >= 0x300 && rune <= 0x36f) continue;
    final base = _foldTable[rune];
    if (base != null) {
      if (gap && out.isNotEmpty) out.write(' ');
      gap = false;
      out.write(base);
      continue;
    }
    if (_isWord(rune)) {
      if (gap && out.isNotEmpty) out.write(' ');
      gap = false;
      out.writeCharCode(rune);
    } else {
      gap = true;
    }
  }
  return out.toString();
}

bool _isWord(int r) {
  if (r >= 0x30 && r <= 0x39) return true;
  if (r >= 0x61 && r <= 0x7a) return true;
  if (r < 0xaa) return false;
  if (r == 0xab || r == 0xbb || r == 0xb7 || r == 0xd7 || r == 0xf7) return false;
  // Ponctuation générale, flèches, symboles, ponctuation CJK.
  if (r >= 0x2000 && r <= 0x2bff) return false;
  if (r >= 0x3000 && r <= 0x303f) return false;
  if (r >= 0xfe30 && r <= 0xfe4f) return false;
  if (r >= 0xff00 && r <= 0xff0f) return false;
  return true;
}

/// Vrai si chaque mot de [query] se trouve quelque part dans [folded],
/// qui est déjà passé par [fold].
bool containsWords(String folded, String query) {
  final q = fold(query);
  if (q.isEmpty) return true;
  for (final word in q.split(' ')) {
    if (!folded.contains(word)) return false;
  }
  return true;
}

/// Compare deux textes comme dans un index : sans accents ni article initial.
int compareNames(String a, String b) {
  final c = sortKey(a).compareTo(sortKey(b));
  return c != 0 ? c : a.compareTo(b);
}

final _article = RegExp(r'^(the|les|le|la|l|un|une|des) (?=\S)');

String sortKey(String name) {
  final f = fold(name);
  final k = f.replaceFirst(_article, '');
  return k.isEmpty ? f : k;
}

/// « 3:48 », « 1:02:09 ».
String clock(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, r = s % 60;
  final sec = r.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// « 31 min », « 6 h 45 ». Moins d'une minute : « 40 s ».
String span(Duration d) {
  if (d.inSeconds < 60) return '${d.inSeconds < 0 ? 0 : d.inSeconds} s';
  final minutes = (d.inSeconds / 60).round();
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}

/// « 41 Mo », « 1,2 Go » (unités décimales, comme Drive).
String bytes(int size) {
  if (size < 1000) return '$size o';
  const units = ['Ko', 'Mo', 'Go', 'To'];
  var v = size / 1000;
  var u = 0;
  while (v >= 999.5 && u < units.length - 1) {
    v /= 1000;
    u++;
  }
  final text = v >= 10 || u == 0 ? v.round().toString() : v.toStringAsFixed(1).replaceAll('.', ',');
  return '${text.endsWith(',0') ? text.substring(0, text.length - 2) : text} ${units[u]}';
}

/// « 1 titre », « 12 titres ».
String count(int n, String one, [String? many]) => '${number(n)} ${n.abs() < 2 ? one : many ?? '${one}s'}';

/// Milliers séparés par une espace insécable fine.
String number(int n) {
  final s = n.abs().toString();
  final out = StringBuffer(n < 0 ? '−' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write('\u202f');
    out.write(s[i]);
  }
  return out.toString();
}

const _months = [
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// « à l'instant », « il y a 4 min », « hier », « mardi », « 12 mars ».
String ago(DateTime then, DateTime now) {
  final d = now.difference(then);
  if (d.inSeconds < 60) return "à l'instant";
  if (d.inMinutes < 60) return 'il y a ${d.inMinutes} min';
  final days = DateTime(now.year, now.month, now.day)
      .difference(DateTime(then.year, then.month, then.day))
      .inHours;
  final n = (days / 24).round();
  if (n == 0) return 'il y a ${d.inHours} h';
  if (n == 1) return 'hier';
  if (n < 7) return _days[then.weekday - 1];
  final day = then.day == 1 ? '1er' : '${then.day}';
  return then.year == now.year ? '$day ${_months[then.month - 1]}' : '$day ${_months[then.month - 1]} ${then.year}';
}

/// Nom du mois, avec l'année si ce n'est pas la courante.
String monthName(DateTime d, DateTime now) =>
    d.year == now.year ? _months[d.month - 1] : '${_months[d.month - 1]} ${d.year}';

/// Première lettre en capitale, le reste inchangé.
String upperFirst(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Texte nettoyé, ou `null` s'il ne reste rien.
String? clean(String? s) {
  if (s == null) return null;
  final t = s.replaceAll('\u0000', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.isEmpty ? null : t;
}

final _featuring = RegExp(r'\s*[\(\[]?\b(?:feat\.?|ft\.?|featuring|avec la participation de)\s+(.+?)[\)\]]?\s*$', caseSensitive: false);

/// Artiste principal : « Nora feat. Duo » donne « Nora ».
String mainArtist(String artist) {
  final m = _featuring.firstMatch(artist);
  if (m == null || m.start == 0) return artist;
  return artist.substring(0, m.start).trim();
}

/// Tous les artistes cités, le principal en premier.
List<String> allArtists(String artist) {
  final main = mainArtist(artist);
  final out = <String>[];
  void add(String s) {
    final t = clean(s);
    if (t != null && !out.any((e) => fold(e) == fold(t))) out.add(t);
  }

  main.split(RegExp(r'\s*(?:;|\s/\s|\u0000)\s*')).forEach(add);
  final m = _featuring.firstMatch(artist);
  if (m != null && m.start > 0) {
    m.group(1)!.split(RegExp(r'\s*(?:;|,|&|\s/\s|\bet\b|\band\b)\s*')).forEach(add);
  }
  return out.isEmpty ? [artist] : out;
}
