/// Lecture et écriture des fichiers de paroles `.lrc`.
library;

import 'dart:convert';
import 'dart:typed_data';

class LyricLine {
  const LyricLine(this.at, this.text);

  /// Instant où la ligne commence.
  final Duration at;
  final String text;

  @override
  bool operator ==(Object other) => other is LyricLine && other.at == at && other.text == text;

  @override
  int get hashCode => Object.hash(at, text);

  @override
  String toString() => '${stamp(at)}$text';
}

class Lyrics {
  const Lyrics({required this.lines, required this.synced, this.tags = const {}});

  static const empty = Lyrics(lines: [], synced: false);

  final List<LyricLine> lines;

  /// Faux : le texte est connu, mais pas le moment de chaque ligne.
  final bool synced;

  /// Titre, artiste… quand le fichier les donne (`ti`, `ar`, `al`, `length`).
  final Map<String, String> tags;

  bool get isEmpty => lines.every((l) => l.text.isEmpty);

  /// Ligne en cours à l'instant [at], ou -1 avant la première.
  int indexAt(Duration at) {
    if (!synced || lines.isEmpty) return -1;
    var lo = 0, hi = lines.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].at <= at) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  String get plainText => lines.map((l) => l.text).join('\n').trim();

  /// Texte complet au format `.lrc` si les lignes sont calées, brut sinon.
  String encode() => synced ? lines.map((l) => l.toString()).join('\n') : lines.map((l) => l.text).join('\n');
}

final _time = RegExp(r'\[(\d{1,3}):([0-5]?\d)(?:[.:](\d{1,3}))?\]');
final _tag = RegExp(r'^\[([a-zA-Z#][a-zA-Z_]*):(.*)\]$');
final _word = RegExp(r'<\d{1,3}:[0-5]?\d(?:[.:]\d{1,3})?>');

/// « [01:23.45] ».
String stamp(Duration d) {
  final cs = (d.inMilliseconds / 10).round().clamp(0, 1 << 40);
  final m = cs ~/ 6000, s = (cs % 6000) ~/ 100, c = cs % 100;
  return '[${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${c.toString().padLeft(2, '0')}]';
}

/// Comprend les variantes courantes : plusieurs instants par ligne, balise
/// `offset`, instants par mot, lignes vides. Un texte sans instant est rendu
/// comme paroles simples.
Lyrics parseLyrics(String source) {
  final text = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final tags = <String, String>{};
  final timed = <LyricLine>[];
  final plain = <String>[];
  var offset = 0;

  for (final raw in text.split('\n')) {
    final line = raw.replaceAll('\ufeff', '').trim();
    final stamps = <Duration>[];
    var rest = line;
    for (Match? m = _time.matchAsPrefix(rest); m != null; m = _time.matchAsPrefix(rest)) {
      stamps.add(_duration(m));
      rest = rest.substring(m.end).trimLeft();
    }
    if (stamps.isNotEmpty) {
      final words = rest.replaceAll(_word, '').replaceAll(RegExp(r'\s+'), ' ').trim();
      for (final s in stamps) {
        timed.add(LyricLine(s, words));
      }
      continue;
    }
    final tag = _tag.firstMatch(line);
    if (tag != null) {
      final key = tag.group(1)!.toLowerCase(), value = tag.group(2)!.trim();
      if (key == 'offset') {
        offset = int.tryParse(value.replaceAll('+', '').trim()) ?? 0;
      } else if (value.isNotEmpty) {
        tags[key] = value;
      }
      continue;
    }
    plain.add(line);
  }

  if (timed.isEmpty) {
    while (plain.isNotEmpty && plain.first.isEmpty) {
      plain.removeAt(0);
    }
    while (plain.isNotEmpty && plain.last.isEmpty) {
      plain.removeLast();
    }
    return Lyrics(
      lines: [for (final l in plain) LyricLine(Duration.zero, l)],
      synced: false,
      tags: tags,
    );
  }

  // Dans un .lrc, une valeur positive d'`offset` fait apparaître le texte plus tôt.
  final shifted = [
    for (final l in timed)
      LyricLine(_atLeastZero(l.at - Duration(milliseconds: offset)), l.text),
  ];
  final order = List.generate(shifted.length, (i) => i)
    ..sort((a, b) {
      final c = shifted[a].at.compareTo(shifted[b].at);
      return c != 0 ? c : a.compareTo(b);
    });
  final lines = <LyricLine>[];
  for (final i in order) {
    final l = shifted[i];
    // Deux silences de suite n'en font qu'un.
    if (l.text.isEmpty && lines.isNotEmpty && lines.last.text.isEmpty) continue;
    lines.add(l);
  }
  // Un fichier dont tous les instants valent zéro n'est pas calé.
  final synced = lines.any((l) => l.at > Duration.zero) || lines.length == 1;
  return Lyrics(lines: lines, synced: synced, tags: tags);
}

Duration _duration(Match m) {
  final fraction = m.group(3);
  final ms = fraction == null ? 0 : int.parse(fraction.padRight(3, '0'));
  return Duration(minutes: int.parse(m.group(1)!), seconds: int.parse(m.group(2)!), milliseconds: ms);
}

Duration _atLeastZero(Duration d) => d.isNegative ? Duration.zero : d;

/// Devine l'encodage d'un fichier texte : UTF-8, UTF-16 ou Windows-1252.
String decodeText(Uint8List data) {
  if (data.length >= 2) {
    if (data[0] == 0xff && data[1] == 0xfe) return _utf16(data, 2, Endian.little);
    if (data[0] == 0xfe && data[1] == 0xff) return _utf16(data, 2, Endian.big);
  }
  final start = data.length >= 3 && data[0] == 0xef && data[1] == 0xbb && data[2] == 0xbf ? 3 : 0;
  try {
    return utf8.decode(Uint8List.sublistView(data, start));
  } on FormatException {
    // UTF-16 sans marque : un octet sur deux est nul dans un texte latin.
    if (data.length >= 8) {
      var even = 0, odd = 0;
      final n = data.length < 400 ? data.length & ~1 : 400;
      for (var i = 0; i < n; i += 2) {
        if (data[i] == 0) even++;
        if (data[i + 1] == 0) odd++;
      }
      if (odd > n / 5) return _utf16(data, 0, Endian.little);
      if (even > n / 5) return _utf16(data, 0, Endian.big);
    }
    return decodeWindows1252(data);
  }
}

String _utf16(Uint8List data, int start, Endian endian) {
  final view = ByteData.sublistView(data);
  final out = <int>[];
  for (var i = start; i + 1 < data.length; i += 2) {
    out.add(view.getUint16(i, endian));
  }
  return String.fromCharCodes(out);
}

const _high = '\u20ac\u0081\u201a\u0192\u201e\u2026\u2020\u2021\u02c6\u2030\u0160\u2039\u0152\u008d\u017d\u008f'
    '\u0090\u2018\u2019\u201c\u201d\u2022\u2013\u2014\u02dc\u2122\u0161\u203a\u0153\u009d\u017e\u0178';

String decodeWindows1252(List<int> data) =>
    String.fromCharCodes([for (final b in data) b >= 0x80 && b < 0xa0 ? _high.codeUnitAt(b - 0x80) : b]);
