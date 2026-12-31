/// Devine titre, artiste et numéro à partir du nom d'un fichier.
/// Dernier recours, quand ni les tags ni l'identification ne donnent rien.
library;

import '../core/text.dart';

class NameGuess {
  const NameGuess({required this.title, this.artist, this.trackNo});

  final String title;
  final String? artist;
  final int? trackNo;
}

final _extension = RegExp(r'\.[A-Za-z0-9]{1,5}$');
final _noise = RegExp(
  r'\s*[\(\[](?:official(?: music)?(?: video| audio| lyric video)?|officiel|clip officiel|audio(?: officiel)?|lyrics?(?: video)?|paroles|hd|hq|4k|320\s?kbps|flac|mp3|visualizer)[\)\]]',
  caseSensitive: false,
);
final _videoId = RegExp(r'\s*[-_ ]?\[[A-Za-z0-9_-]{11}\]$');
final _number = RegExp(r'^\(?(?:(\d)[-.])?(\d{1,3})\)?(?:\s*[-._)]\s*|\s+)(?=\S)');
final _copy = RegExp(r'\s*(?:\(\d{1,2}\)|- copie(?: \(\d+\))?|- copy(?: \(\d+\))?)$', caseSensitive: false);

NameGuess guessFromName(String fileName) {
  var name = fileName.split(RegExp(r'[\\/]')).last.replaceFirst(_extension, '');
  // « titre_du_morceau » : les tirets bas servent d'espaces.
  if (!name.contains(' ') && name.contains('_')) {
    name = name.replaceAll('_', ' ');
  }
  name = name.replaceAll('\u2013', '-').replaceAll('\u2014', '-');
  name = name.replaceFirst(_videoId, '').replaceAll(_noise, '').replaceFirst(_copy, '');
  name = clean(name) ?? '';

  int? track;
  final m = _number.firstMatch(name);
  if (m != null) {
    final rest = name.substring(m.end);
    // « 99 Luftballons » ou « 7 rings » sont des titres, pas des numéros.
    final sure = m.group(0)!.contains(RegExp(r'[-._)]')) || m.group(2)!.startsWith('0');
    if (rest.isNotEmpty && sure) {
      track = int.parse(m.group(2)!);
      name = rest;
    }
  }

  final parts = name.split(RegExp(r'\s+-\s+')).map(clean).whereType<String>().toList();
  if (parts.length >= 3) {
    // « Artiste - Album - 03 - Titre » ou « Artiste - 03 - Titre ».
    final numbers = parts.where((p) => RegExp(r'^\d{1,3}$').hasMatch(p)).toList();
    if (numbers.isNotEmpty) track ??= int.parse(numbers.first);
    final words = parts.where((p) => !RegExp(r'^\d{1,3}$').hasMatch(p)).toList();
    if (words.length >= 2) return NameGuess(title: words.last, artist: words.first, trackNo: track);
  }
  if (parts.length == 2) {
    final n = RegExp(r'^\d{1,3}$').hasMatch(parts.first) ? int.parse(parts.first) : null;
    if (n != null) return NameGuess(title: parts.last, trackNo: track ?? n);
    return NameGuess(title: parts.last, artist: parts.first, trackNo: track);
  }
  final title = parts.isEmpty ? clean(fileName.replaceFirst(_extension, '')) ?? 'Sans titre' : parts.first;
  return NameGuess(title: title, trackNo: track);
}
