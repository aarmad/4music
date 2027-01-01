/// Playlists `.m3u` et `.m3u8` des autres lecteurs.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/text.dart';

/// Une ligne : l'emplacement du fichier, et « Artiste - Titre » s'il est donné.
typedef M3uLine = ({String path, String? label});

({String? name, List<M3uLine> lines}) parseM3u(String text) {
  String? name, label;
  final lines = <M3uLine>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.replaceFirst('\ufeff', '').trim();
    if (line.startsWith('#PLAYLIST:')) name = clean(line.substring(10));
    if (line.startsWith('#EXTINF:')) {
      final cut = line.indexOf(',');
      label = cut < 0 ? null : clean(line.substring(cut + 1));
    }
    if (line.isEmpty || line.startsWith('#')) continue;
    lines.add((path: line, label: label));
    label = null;
  }
  return (name: name, lines: lines);
}

/// Emplacement complet d'une ligne, lue depuis [folder]. `null` pour une radio.
String? placeOf(String line, String folder) {
  if (line.startsWith('file:')) {
    try {
      return p.normalize(Uri.parse(line).toFilePath());
    } on Object {
      return null;
    }
  }
  if (line.contains('://')) return null;
  final path = Platform.isWindows ? line.replaceAll('/', r'\') : line.replaceAll(r'\', '/');
  return p.normalize(p.join(folder, path));
}
