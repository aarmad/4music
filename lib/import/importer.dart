/// Ajout de fichiers : copie, empreinte, lecture des tags, rangement.
///
/// Les fichiers choisis sont seulement lus. L'appli travaille sur sa copie.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/text.dart';
import '../data/library.dart';
import '../lyrics/lrc.dart';
import 'filename.dart';
import 'm3u.dart';
import 'tags.dart';

/// Un fichier à ajouter : un chemin sur ordinateur, une adresse sur Android.
class Incoming {
  const Incoming(this.name, {this.path, this.uri, this.folder, this.play = false});

  Incoming.file(String this.path) : name = p.basename(path), uri = null, folder = p.dirname(path), play = false;

  final String name;
  final String? path, uri;

  /// Dossier d'où il vient, pour retrouver ses paroles.
  final String? folder;

  /// Ouvert avec l'appli, et pas seulement partagé : il faut le jouer.
  final bool play;

  String get ext => p.extension(name).replaceFirst('.', '').toLowerCase();
  bool get isLyrics => ext == 'lrc';
  bool get isPlaylist => ext == 'm3u' || ext == 'm3u8';
}

enum ItemState { waiting, working, added, known, restored, attached, failed }

class ImportItem {
  ImportItem(this.source, [this.lyrics]);

  final Incoming source;

  /// Fichier `.lrc` du même nom.
  final Incoming? lyrics;
  ItemState state = ItemState.waiting;
  String? trackId, message;

  /// Nom de la playlist reprise.
  String? playlist;

  bool get isOver => state != ItemState.waiting && state != ItemState.working;
}

/// Copie [Incoming.uri] vers un fichier et rend son empreinte SHA-256.
typedef UriCopier = Future<String> Function(String uri, String target);

class Importer extends ChangeNotifier {
  Importer(this.library, {this.copyUri});

  final Library library;
  final UriCopier? copyUri;

  /// Ajouts de la session, les plus récents à la fin.
  final List<ImportItem> items = [];
  bool _busy = false;
  int _serial = 0;

  bool get busy => _busy;
  int get left => items.where((i) => !i.isOver).length;

  static const extensions = ['mp3', 'flac', 'lrc', 'm3u', 'm3u8'];

  /// Développe les dossiers en fichiers. Ce qui n'est ni de la musique, ni des
  /// paroles, ni une playlist y est ignoré ; un fichier choisi seul est toujours
  /// gardé, et une playlist choisie seule amène ses morceaux.
  static Future<List<Incoming>> expand(Iterable<String> paths) async {
    final out = <Incoming>[];
    for (final path in paths) {
      if (!await FileSystemEntity.isDirectory(path)) {
        final f = Incoming.file(path);
        if (f.isPlaylist) out.addAll(await _inside(f));
        out.add(f);
        continue;
      }
      final found = <String>[];
      try {
        await for (final e in Directory(path).list(recursive: true, followLinks: false).handleError((_) {})) {
          if (e is File && extensions.contains(p.extension(e.path).replaceFirst('.', '').toLowerCase())) found.add(e.path);
        }
      } on FileSystemException {
        // Dossier protégé : on garde ce qui a pu être lu.
      }
      found.sort();
      out.addAll(found.map(Incoming.file));
    }
    return out;
  }

  static Future<List<Incoming>> _inside(Incoming list) async {
    try {
      final text = decodeText(await File(list.path!).readAsBytes());
      return [
        for (final line in parseM3u(text).lines)
          if (placeOf(line.path, list.folder!) case final path? when File(path).existsSync())
            if (Incoming.file(path) case final f when !f.isLyrics && !f.isPlaylist) f,
      ];
    } on FileSystemException {
      return const [];
    }
  }

  static String _base(String name) {
    var b = p.basenameWithoutExtension(name);
    if (extensions.contains(p.extension(b).replaceFirst('.', '').toLowerCase())) b = p.basenameWithoutExtension(b);
    return b.trim().toLowerCase();
  }

  /// Ajoute des fichiers, puis attend que tout soit rangé.
  Future<List<ImportItem>> add(List<Incoming> files) async {
    // Même nom et même dossier d'abord : « 01 - Intro » existe dans dix albums.
    final near = <(String?, String), Incoming>{}, any = <String, List<Incoming>>{};
    for (final f in files) {
      if (!f.isLyrics) continue;
      near[(f.folder, _base(f.name))] = f;
      (any[_base(f.name)] ??= []).add(f);
    }
    final used = <Incoming>{};
    final made = <ImportItem>[];
    for (final f in files) {
      if (f.isLyrics || f.isPlaylist) continue;
      final base = _base(f.name), others = any[base];
      final pair = near[(f.folder, base)] ?? _sidecar(f) ?? (others?.length == 1 ? others!.single : null);
      if (pair != null) used.add(pair);
      made.add(ImportItem(f, pair));
    }
    // Les paroles seules et les playlists passent en dernier : leurs morceaux
    // viennent peut-être d'être ajoutés.
    made.addAll([for (final l in files) if (l.isLyrics && !used.contains(l)) ImportItem(l)]);
    made.addAll([for (final l in files) if (l.isPlaylist) ImportItem(l)]);
    items.addAll(made);
    notifyListeners();
    if (_busy) {
      while (made.any((i) => !i.isOver)) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      return made;
    }
    _busy = true;
    try {
      while (true) {
        final next = items.where((i) => i.state == ItemState.waiting).firstOrNull;
        if (next == null) break;
        next.state = ItemState.working;
        notifyListeners();
        await _handle(next);
        notifyListeners();
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
    return made;
  }

  /// Oublie les ajouts terminés.
  void clear() {
    items.removeWhere((i) => i.isOver);
    notifyListeners();
  }

  static Incoming? _sidecar(Incoming f) {
    final path = f.path;
    if (path == null) return null;
    for (final ext in ['.lrc', '.LRC', '.Lrc']) {
      final file = File(p.setExtension(path, ext));
      if (file.existsSync()) return Incoming.file(file.path);
    }
    return null;
  }

  Future<void> _handle(ImportItem item) async {
    final temp = File(p.join(library.paths.temp.path, 'ajout-${_serial++}'));
    try {
      if (item.source.isLyrics) {
        await _attach(item, temp);
      } else if (item.source.isPlaylist) {
        await _playlist(item);
      } else {
        await _track(item, temp);
      }
    } on FileSystemException catch (e) {
      item.state = ItemState.failed;
      item.message = _reason(e);
    } on Object catch (e) {
      item.state = ItemState.failed;
      item.message = 'Fichier illisible';
      debugPrint('Ajout de ${item.source.name} : $e');
    } finally {
      try {
        if (temp.existsSync()) temp.deleteSync();
      } on FileSystemException {
        // Sera effacé au prochain démarrage.
      }
    }
  }

  static String _reason(FileSystemException e) => switch (e.osError?.errorCode) {
        112 || 39 || 28 => 'Plus de place',
        5 || 13 || 32 => 'Fichier protégé',
        2 || 3 => 'Fichier introuvable',
        _ => 'Fichier illisible',
      };

  Future<void> _track(ImportItem item, File temp) async {
    final src = item.source;
    final String? hash = src.path == null ? await copyUri!(src.uri!, temp.path) : null;
    final got = await _prepare(src.path, temp.path, hash);
    final tags = got.tags;
    if (tags == null) {
      item.state = ItemState.failed;
      item.message = 'Ni MP3 ni FLAC';
      return;
    }
    item.trackId = got.hash;
    final lrc = item.lyrics == null ? null : await readText(item.lyrics!);
    final known = library.track(got.hash);
    if (known != null) {
      final file = library.audioFile(known);
      // La copie avait disparu : on la remet.
      if (!file.existsSync()) await _store(temp, file);
      if (known.isDeleted) await library.restore([known.id]);
      if (lrc != null) await library.setLyrics(known.id, LyricSource.file, lrc);
      item.state = known.isDeleted ? ItemState.restored : ItemState.known;
      return;
    }
    await _store(temp, library.paths.audioFile(got.hash, tags.kind));
    final art = tags.cover;
    final cover = art == null ? null : await library.storeCover(art, got.coverHash!);
    await library.add(NewTrack(
      id: got.hash,
      ext: tags.kind,
      size: got.size,
      name: src.name,
      tags: tags,
      cover: cover,
      lrc: lrc,
    ));
    // Un morceau effacé il y a longtemps puis rajouté doit bien revenir.
    if (library.track(got.hash)?.isDeleted ?? false) await library.restore([got.hash]);
    item.state = ItemState.added;
  }

  Future<void> _store(File temp, File target) async {
    await target.parent.create(recursive: true);
    if (target.existsSync()) await target.delete();
    await temp.rename(target.path);
  }

  /// Contenu d'un petit fichier choisi : image ou paroles.
  Future<Uint8List> readBytes(Incoming f) async {
    if (f.path != null) return File(f.path!).readAsBytes();
    final temp = File(p.join(library.paths.temp.path, 'lecture-${_serial++}'));
    await copyUri!(f.uri!, temp.path);
    final data = await temp.readAsBytes();
    await temp.delete();
    return data;
  }

  Future<String> readText(Incoming f) async => decodeText(await readBytes(f));

  Future<void> _attach(ImportItem item, File temp) async {
    final text = await readText(item.source);
    final lyrics = parseLyrics(text);
    if (lyrics.isEmpty) {
      item.state = ItemState.failed;
      item.message = 'Fichier vide';
      return;
    }
    final id = _match(item.source.name, lyrics);
    if (id == null) {
      item.state = ItemState.failed;
      item.message = 'Aucun morceau à ce nom';
      return;
    }
    await library.setLyrics(id, LyricSource.file, text);
    item.trackId = id;
    item.state = ItemState.attached;
  }

  /// Morceau auquel vont des paroles seules, seulement si c'est sans ambiguïté.
  String? _match(String name, Lyrics lyrics) {
    final base = _base(name);
    final same = [for (final t in library.tracks) if (_base(t.originalName) == base) t.id];
    if (same.length == 1) return same.single;
    final guess = guessFromName(name);
    return _titled(lyrics.tags['ti'], lyrics.tags['ar']) ?? _titled(guess.title, guess.artist);
  }

  /// Le seul morceau qui porte ce titre, et cet artiste s'il est connu.
  String? _titled(String? title, String? artist) {
    if (title == null) return null;
    final t = fold(title), a = artist == null ? null : fold(mainArtist(artist));
    final hits = [
      for (final x in library.tracks)
        if (fold(x.title) == t && (a == null || fold(x.by).contains(a))) x.id,
    ];
    return hits.length == 1 ? hits.single : null;
  }

  /// Refait une playlist d'un autre lecteur, avec les morceaux retrouvés.
  Future<void> _playlist(ImportItem item) async {
    final src = item.source, list = parseM3u(await readText(src));
    String key(String path) => p.normalize(path).toLowerCase();
    // L'emplacement exact d'abord, puis le nom du fichier, puis le titre.
    final here = {
      for (final i in items)
        if (i.trackId != null && !i.source.isLyrics) key(i.source.path ?? p.join(i.source.folder ?? '', i.source.name)): i.trackId!,
    };
    final named = <String, List<String>>{};
    for (final t in library.tracks) {
      (named[_base(t.originalName)] ??= []).add(t.id);
    }
    final found = <String>[];
    for (final line in list.lines) {
      final path = placeOf(line.path, src.folder ?? ''), same = named[_base(line.path.split(RegExp(r'[\\/]')).last)];
      final guess = line.label == null ? null : guessFromName(line.label!);
      final id = (path == null ? null : here[key(path)]) ?? (same?.length == 1 ? same!.single : _titled(guess?.title, guess?.artist));
      if (id != null) found.add(id);
    }
    if (found.isEmpty) {
      item.state = ItemState.failed;
      item.message = 'Aucun de ses morceaux ici';
      return;
    }
    final name = item.playlist = list.name ?? p.basenameWithoutExtension(src.name);
    // Reprise une seconde fois, elle se complète au lieu de se répéter.
    final old = library.playlists.where((l) => fold(l.name) == fold(name)).firstOrNull;
    old == null ? await library.createPlaylist(name, found) : await library.addToPlaylist(old.id, found);
    item.message = 'Playlist · ${count(found.length, 'titre')}${found.length < list.lines.length ? ' sur ${list.lines.length}' : ''}';
    item.state = ItemState.attached;
  }
}

class _Prepared {
  const _Prepared(this.hash, this.size, this.tags, this.coverHash);

  final String hash;
  final int size;
  final AudioTags? tags;
  final String? coverHash;
}

/// Copie (sauf si [hash] est déjà connu) et lit les tags, hors de l'interface.
Future<_Prepared> _prepare(String? from, String to, String? hash) => Isolate.run(() {
      final sum = hash ?? copyAndHash(from!, to);
      final copy = File(to);
      final tags = readTags(copy);
      final art = tags?.cover;
      return _Prepared(sum, copy.lengthSync(), tags, art == null ? null : sha256.convert(art).toString());
    });

/// Copie un fichier ouvert en lecture seule et calcule son empreinte.
String copyAndHash(String from, String to) {
  final input = File(from).openSync();
  try {
    final output = File(to).openSync(mode: FileMode.writeOnly);
    try {
      final result = _Result();
      final hash = sha256.startChunkedConversion(result);
      final buffer = Uint8List(1 << 20);
      while (true) {
        final n = input.readIntoSync(buffer);
        if (n == 0) break;
        output.writeFromSync(buffer, 0, n);
        hash.addSlice(buffer, 0, n, false);
      }
      hash.close();
      output.flushSync();
      return result.value.toString();
    } finally {
      output.closeSync();
    }
  } finally {
    input.closeSync();
  }
}

class _Result implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// Empreinte d'un texte, pour les clés de cache.
String shortHash(String text) => sha256.convert(utf8.encode(text)).toString().substring(0, 24);
