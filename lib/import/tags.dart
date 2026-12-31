/// Lecture des informations d'un MP3 ou d'un FLAC.
///
/// Le fichier est ouvert en lecture seule. Une partie abîmée est ignorée : on
/// garde tout ce qui a pu être lu avant.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/text.dart';
import '../lyrics/lrc.dart';

class AudioTags {
  AudioTags(this.kind);

  /// `mp3` ou `flac`, d'après le contenu et non l'extension.
  final String kind;

  String? title, artist, album, albumArtist, genre;
  int? year, trackNo, discNo;

  /// Paroles rangées dans le fichier, au format `.lrc` si elles sont calées.
  String? lyrics;

  Uint8List? cover;

  /// Correction de volume ReplayGain, en décibels.
  double? gain;

  /// Identifiants MusicBrainz, quand un logiciel les a déjà inscrits.
  String? recordingId, releaseId;

  Duration duration = Duration.zero;
  int? bitrate, sampleRate;

  int _coverRank = 99;
  bool _compilation = false;

  void _offerCover(Uint8List data, int type) {
    if (data.length < 32 || imageExtension(data) == null) return;
    // La face avant d'abord, puis « autre », puis le reste.
    final rank = type == 3 ? 0 : (type == 0 ? 1 : 2);
    if (rank < _coverRank) {
      _coverRank = rank;
      cover = data;
    }
  }

  void _finish() {
    title = clean(title);
    artist = clean(artist);
    album = clean(album);
    albumArtist = clean(albumArtist);
    genre = clean(genre);
    if (_compilation) albumArtist ??= 'Divers artistes';
    if (year != null && (year! < 1000 || year! > 2200)) year = null;
    if (trackNo != null && trackNo! <= 0) trackNo = null;
    if (discNo != null && discNo! <= 0) discNo = null;
    final l = lyrics?.trim();
    lyrics = l == null || l.isEmpty ? null : l;
  }
}

/// Extension de l'image d'après ses premiers octets, ou `null`.
String? imageExtension(Uint8List d) {
  if (d.length < 12) return null;
  if (d[0] == 0xff && d[1] == 0xd8 && d[2] == 0xff) return 'jpg';
  if (d[0] == 0x89 && d[1] == 0x50 && d[2] == 0x4e && d[3] == 0x47) return 'png';
  if (d[0] == 0x47 && d[1] == 0x49 && d[2] == 0x46) return 'gif';
  if (d[0] == 0x42 && d[1] == 0x4d) return 'bmp';
  if (d[0] == 0x52 && d[1] == 0x49 && d[2] == 0x46 && d[3] == 0x46 && d[8] == 0x57 && d[9] == 0x45) return 'webp';
  return null;
}

/// Rend `null` si le contenu n'est ni un MP3 ni un FLAC.
AudioTags? readTags(File file) {
  final raf = file.openSync();
  try {
    final src = _Source(raf);
    var start = 0;
    final id3 = <_Id3>[];
    // Certains fichiers portent plusieurs blocs ID3 à la suite.
    for (var i = 0; i < 4; i++) {
      final tag = _readId3(src, start);
      if (tag == null) break;
      id3.add(tag);
      start = tag.end;
    }
    final head = src.read(start, 4);
    if (head.length == 4 && ascii.decode(head, allowInvalid: true) == 'fLaC') {
      final tags = AudioTags('flac');
      _guard(() => _readFlac(src, start + 4, tags));
      for (final t in id3) {
        _guard(() => t.fill(tags));
      }
      return tags.._finish();
    }
    final tags = AudioTags('mp3');
    if (!_readMpeg(src, start, tags)) return null;
    for (final t in id3) {
      _guard(() => t.fill(tags));
    }
    _guard(() => _readTail(src, tags));
    return tags.._finish();
  } finally {
    raf.closeSync();
  }
}

void _guard(void Function() read) {
  try {
    read();
  } on Object {
    // Bloc abîmé : ce qui a été lu avant reste valable.
  }
}

class _Source {
  _Source(this.raf) : length = raf.lengthSync();

  final RandomAccessFile raf;
  final int length;

  Uint8List read(int at, int count) {
    if (at >= length || count <= 0) return Uint8List(0);
    raf.setPositionSync(at);
    return raf.readSync(math.min(count, length - at));
  }
}

int _be32(Uint8List d, int i) => (d[i] << 24) | (d[i + 1] << 16) | (d[i + 2] << 8) | d[i + 3];
int _be24(Uint8List d, int i) => (d[i] << 16) | (d[i + 1] << 8) | d[i + 2];
int _le32(Uint8List d, int i) => d[i] | (d[i + 1] << 8) | (d[i + 2] << 16) | (d[i + 3] << 24);
int _safe32(Uint8List d, int i) =>
    ((d[i] & 0x7f) << 21) | ((d[i + 1] & 0x7f) << 14) | ((d[i + 2] & 0x7f) << 7) | (d[i + 3] & 0x7f);

int? _firstInt(String? s) {
  final m = s == null ? null : RegExp(r'\d+').firstMatch(s);
  return m == null ? null : int.tryParse(m.group(0)!);
}

int? _yearOf(String? s) {
  final m = s == null ? null : RegExp(r'(?<!\d)(1\d{3}|2[01]\d{2})(?!\d)').firstMatch(s);
  return m == null ? null : int.parse(m.group(1)!);
}

double? _decibels(String? s) {
  final m = s == null ? null : RegExp(r'[-+]?\d+(?:[.,]\d+)?').firstMatch(s);
  final v = m == null ? null : double.tryParse(m.group(0)!.replaceAll(',', '.'));
  return v == null || v.abs() > 60 ? null : v;
}

final _mbid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

String? _uuid(String? s) {
  final t = s?.trim().toLowerCase();
  return t != null && _mbid.hasMatch(t) ? t : null;
}

/// Champs nommés, communs aux commentaires FLAC, aux tags APE et aux champs
/// libres des MP3.
void _named(AudioTags t, String key, String value) {
  switch (key.toUpperCase().replaceAll(RegExp(r'[\s_\-]'), '')) {
    case 'TITLE':
      t.title ??= value;
    case 'ARTIST':
      t.artist ??= value;
    case 'ALBUM':
      t.album ??= value;
    case 'ALBUMARTIST':
      t.albumArtist ??= value;
    case 'GENRE':
      t.genre ??= value;
    case 'DATE' || 'YEAR' || 'ORIGINALDATE' || 'ORIGINALYEAR' || 'RELEASEDATE':
      t.year ??= _yearOf(value);
    case 'TRACKNUMBER' || 'TRACK':
      t.trackNo ??= _firstInt(value);
    case 'DISCNUMBER' || 'DISC':
      t.discNo ??= _firstInt(value);
    case 'SYNCEDLYRICS' || 'LRC':
      t.lyrics = _better(t.lyrics, value);
    case 'LYRICS' || 'UNSYNCEDLYRICS' || 'UNSYNCHRONISEDLYRICS' || 'UNSYNCLYRICS':
      t.lyrics = _better(t.lyrics, value);
    case 'REPLAYGAINTRACKGAIN':
      t.gain ??= _decibels(value);
    case 'MUSICBRAINZTRACKID' || 'MUSICBRAINZRECORDINGID':
      t.recordingId ??= _uuid(value);
    case 'MUSICBRAINZALBUMID' || 'MUSICBRAINZRELEASEID':
      t.releaseId ??= _uuid(value);
    case 'COMPILATION':
      if (value.trim() == '1') t._compilation = true;
  }
}

/// Entre deux paroles, préfère celles qui sont calées.
String? _better(String? a, String b) {
  if (b.trim().isEmpty) return a;
  if (a == null) return b;
  return !parseLyrics(a).synced && parseLyrics(b).synced ? b : a;
}

// --- FLAC -------------------------------------------------------------------

void _readFlac(_Source src, int start, AudioTags t) {
  var at = start;
  var audio = 0;
  while (at + 4 <= src.length) {
    final h = src.read(at, 4);
    final type = h[0] & 0x7f, last = h[0] & 0x80 != 0, size = _be24(h, 1);
    at += 4;
    if (type == 127 || at + size > src.length) break;
    switch (type) {
      case 0:
        final d = src.read(at, size);
        final rate = (d[10] << 12) | (d[11] << 4) | (d[12] >> 4);
        final samples = ((d[13] & 0x0f) * 0x100000000) + _be32(d, 14);
        if (rate > 0) {
          t.sampleRate = rate;
          t.duration = Duration(microseconds: samples * 1000000 ~/ rate);
        }
      case 4:
        _guard(() => _vorbis(src.read(at, size), t));
      case 6:
        _guard(() => _flacPicture(src.read(at, size), t));
    }
    at += size;
    audio = at;
    if (last) break;
  }
  final ms = t.duration.inMilliseconds;
  if (ms > 0 && audio > 0) t.bitrate = ((src.length - audio) * 8 / ms).round();
}

void _vorbis(Uint8List d, AudioTags t) {
  var at = 4 + _le32(d, 0);
  final n = _le32(d, at);
  at += 4;
  final all = <String, List<String>>{};
  for (var i = 0; i < n && at + 4 <= d.length; i++) {
    final size = _le32(d, at);
    at += 4;
    if (size < 0 || at + size > d.length) break;
    final text = utf8.decode(Uint8List.sublistView(d, at, at + size), allowMalformed: true);
    at += size;
    final eq = text.indexOf('=');
    if (eq <= 0) continue;
    final key = text.substring(0, eq).toUpperCase(), value = text.substring(eq + 1);
    if (key == 'METADATA_BLOCK_PICTURE') {
      _guard(() => _flacPicture(base64.decode(value.trim()), t));
      continue;
    }
    if (value.trim().isNotEmpty) all.putIfAbsent(key, () => []).add(value);
  }
  for (final e in all.entries) {
    // Plusieurs artistes ou genres : ils sont tous gardés.
    final many = e.key == 'ARTIST' || e.key == 'GENRE' || e.key.replaceAll(' ', '') == 'ALBUMARTIST';
    _named(t, e.key, many ? e.value.toSet().join('; ') : e.value.first);
  }
}

void _flacPicture(Uint8List d, AudioTags t) {
  final type = _be32(d, 0);
  var at = 4;
  at += 4 + _be32(d, at);
  at += 4 + _be32(d, at);
  at += 16;
  final size = _be32(d, at);
  at += 4;
  if (size <= 0 || at + size > d.length) return;
  t._offerCover(Uint8List.fromList(Uint8List.sublistView(d, at, at + size)), type);
}

// --- ID3v2 ------------------------------------------------------------------

class _Id3 {
  _Id3(this.version, this.data, this.end, this.unsync);

  final int version;
  final Uint8List data;

  /// Position du premier octet après ce bloc.
  final int end;
  final bool unsync;

  void fill(AudioTags t) {
    var at = 0;
    final head = version == 2 ? 6 : 10;
    while (at + head <= data.length) {
      if (data[at] == 0) break;
      final id = latin1.decode(Uint8List.sublistView(data, at, at + (version == 2 ? 3 : 4)));
      if (!_frameId.hasMatch(id)) break;
      final size = _frameSize(at);
      final flags = version == 2 ? 0 : (data[at + 8] << 8) | data[at + 9];
      at += head;
      if (size <= 0) continue;
      if (at + size > data.length) break;
      final body = Uint8List.sublistView(data, at, at + size);
      at += size;
      _guard(() {
        final d = _payload(body, flags);
        if (d != null && d.isNotEmpty) _frame(t, id, d);
      });
    }
  }

  int _frameSize(int at) {
    if (version == 2) return _be24(data, at + 3);
    final plain = _be32(data, at + 4);
    if (version == 3) return plain;
    final safe = _safe32(data, at + 4);
    if (safe == plain) return safe;
    // De vieux logiciels écrivent la taille en binaire normal dans un ID3v2.4 :
    // on garde celle qui mène à un bloc suivant plausible.
    if (_plausible(at + 10 + safe)) return safe;
    return _plausible(at + 10 + plain) ? plain : safe;
  }

  bool _plausible(int next) {
    if (next == data.length) return true;
    if (next > data.length) return false;
    if (data[next] == 0) return true;
    if (next + 4 > data.length) return false;
    return _frameId.hasMatch(latin1.decode(Uint8List.sublistView(data, next, next + 4)));
  }

  Uint8List? _payload(Uint8List body, int flags) {
    var d = body;
    if (version == 3) {
      if (flags & 0x40 != 0) return null;
      if (flags & 0x20 != 0) d = Uint8List.sublistView(d, 1);
      if (flags & 0x80 != 0) d = Uint8List.fromList(zlib.decode(Uint8List.sublistView(d, 4)));
    } else if (version == 4) {
      if (flags & 0x04 != 0) return null;
      if (flags & 0x40 != 0) d = Uint8List.sublistView(d, 1);
      if (flags & 0x01 != 0) d = Uint8List.sublistView(d, 4);
      if (flags & 0x02 != 0 || unsync) d = _resync(d);
      if (flags & 0x08 != 0) d = Uint8List.fromList(zlib.decode(d));
    }
    return d;
  }
}

final _frameId = RegExp(r'^[A-Z][A-Z0-9]{2,3}$');

_Id3? _readId3(_Source src, int at) {
  final h = src.read(at, 10);
  if (h.length < 10 || h[0] != 0x49 || h[1] != 0x44 || h[2] != 0x33) return null;
  final version = h[3], flags = h[5];
  if (h[3] == 0xff || h[4] == 0xff || (h[6] | h[7] | h[8] | h[9]) & 0x80 != 0) return null;
  final size = _safe32(h, 6);
  final end = at + 10 + size + (version == 4 && flags & 0x10 != 0 ? 10 : 0);
  if (version < 2 || version > 4) return _Id3(3, Uint8List(0), end, false);
  var data = src.read(at + 10, size);
  var unsync = flags & 0x80 != 0;
  if (unsync && version < 4) {
    data = _resync(data);
    unsync = false;
  }
  if (flags & 0x40 != 0 && version > 2 && data.length > 4) {
    final skip = version == 3 ? 4 + _be32(data, 0) : _safe32(data, 0);
    if (skip > 0 && skip < data.length) data = Uint8List.sublistView(data, skip);
  }
  return _Id3(version, data, end, unsync);
}

Uint8List _resync(Uint8List d) {
  final out = Uint8List(d.length);
  var n = 0;
  for (var i = 0; i < d.length; i++) {
    out[n++] = d[i];
    if (d[i] == 0xff && i + 1 < d.length && d[i + 1] == 0) i++;
  }
  return Uint8List.sublistView(out, 0, n);
}

/// Texte d'un bloc ID3. L'encodage annoncé « latin » est souvent faux : on
/// reconnaît l'UTF-8 et on lit le reste en Windows-1252.
String _decode(int encoding, Uint8List d) {
  switch (encoding) {
    case 1 || 2:
      var bytes = d;
      var endian = encoding == 2 ? Endian.big : Endian.little;
      if (bytes.length >= 2) {
        if (bytes[0] == 0xff && bytes[1] == 0xfe) {
          endian = Endian.little;
          bytes = Uint8List.sublistView(bytes, 2);
        } else if (bytes[0] == 0xfe && bytes[1] == 0xff) {
          endian = Endian.big;
          bytes = Uint8List.sublistView(bytes, 2);
        }
      }
      final view = ByteData.sublistView(bytes);
      return String.fromCharCodes([
        for (var i = 0; i + 1 < bytes.length; i += 2) view.getUint16(i, endian),
      ]);
    case 3:
      return utf8.decode(d, allowMalformed: true);
    default:
      try {
        return utf8.decode(d);
      } on FormatException {
        return decodeWindows1252(d);
      }
  }
}

/// Coupe un bloc sur les fins de chaîne de son encodage.
List<Uint8List> _split(int encoding, Uint8List d, {int limit = 1 << 30}) {
  final out = <Uint8List>[];
  final wide = encoding == 1 || encoding == 2;
  var from = 0;
  var i = 0;
  while (out.length < limit - 1 && i + (wide ? 1 : 0) < d.length) {
    final end = wide ? d[i] == 0 && d[i + 1] == 0 : d[i] == 0;
    if (end) {
      out.add(Uint8List.sublistView(d, from, i));
      from = i + (wide ? 2 : 1);
    }
    i += wide ? (end ? 2 : 2) : 1;
  }
  out.add(Uint8List.sublistView(d, math.min(from, d.length)));
  return out;
}

String _textFrame(Uint8List d) => _split(d[0], Uint8List.sublistView(d, 1))
    .map((p) => _decode(d[0], p).replaceAll('\u0000', '').trim())
    .where((s) => s.isNotEmpty)
    .toSet()
    .join('; ');

void _frame(AudioTags t, String id, Uint8List d) {
  switch (id) {
    case 'TIT2' || 'TT2':
      t.title ??= _textFrame(d);
    case 'TPE1' || 'TP1':
      t.artist ??= _textFrame(d);
    case 'TALB' || 'TAL':
      t.album ??= _textFrame(d);
    case 'TPE2' || 'TP2':
      t.albumArtist ??= _textFrame(d);
    case 'TCON' || 'TCO':
      t.genre ??= _genre(_textFrame(d));
    case 'TDRC' || 'TYER' || 'TYE' || 'TDRL' || 'TDOR' || 'TORY':
      t.year ??= _yearOf(_textFrame(d));
    case 'TRCK' || 'TRK':
      t.trackNo ??= _firstInt(_textFrame(d));
    case 'TPOS' || 'TPA':
      t.discNo ??= _firstInt(_textFrame(d));
    case 'TCMP' || 'TCP':
      if (_textFrame(d) == '1') t._compilation = true;
    case 'TXXX' || 'TXX':
      final p = _split(d[0], Uint8List.sublistView(d, 1), limit: 2);
      if (p.length == 2) {
        final key = _decode(d[0], p[0]), value = _decode(d[0], p[1]).replaceAll('\u0000', '').trim();
        if (value.isNotEmpty) _named(t, key, value);
      }
    case 'UFID' || 'UFI':
      final end = d.indexOf(0);
      if (end > 0 && latin1.decode(Uint8List.sublistView(d, 0, end)).contains('musicbrainz')) {
        t.recordingId ??= _uuid(latin1.decode(Uint8List.sublistView(d, end + 1)));
      }
    case 'USLT' || 'ULT':
      final p = _split(d[0], Uint8List.sublistView(d, 4), limit: 2);
      t.lyrics = _better(t.lyrics, _decode(d[0], p.last).replaceAll('\u0000', ''));
    case 'SYLT' || 'SLT':
      final l = _syncedFrame(d);
      if (l != null) t.lyrics = _better(t.lyrics, l);
    case 'APIC':
      final p = _split(0, Uint8List.sublistView(d, 1), limit: 2);
      if (p.length < 2 || p[1].isEmpty) return;
      final rest = _split(d[0], Uint8List.sublistView(p[1], 1), limit: 2);
      if (rest.length == 2) t._offerCover(_image(rest[1]), p[1][0]);
    case 'PIC':
      final rest = _split(d[0], Uint8List.sublistView(d, 5), limit: 2);
      if (rest.length == 2) t._offerCover(_image(rest[1]), d[4]);
  }
}

/// La description d'une image est parfois mal terminée : on se recale sur le
/// vrai début de l'image.
Uint8List _image(Uint8List d) {
  for (var i = 0; i < 4 && i + 12 < d.length; i++) {
    final v = Uint8List.sublistView(d, i);
    if (imageExtension(v) != null) return Uint8List.fromList(v);
  }
  return d;
}

String? _syncedFrame(Uint8List d) {
  final encoding = d[0];
  // Seuls les instants en millisecondes et les vraies paroles nous servent.
  if (d[4] != 2 || (d[5] != 1 && d[5] != 2)) return null;
  final wide = encoding == 1 || encoding == 2;
  var at = 6;
  int endOf(int from) {
    var i = from;
    while (i + (wide ? 1 : 0) < d.length && !(d[i] == 0 && (!wide || d[i + 1] == 0))) {
      i += wide ? 2 : 1;
    }
    return i;
  }

  at = endOf(at) + (wide ? 2 : 1);
  final lines = <LyricLine>[];
  while (at < d.length) {
    final end = endOf(at);
    final after = end + (wide ? 2 : 1);
    if (after + 4 > d.length) break;
    final text = _decode(encoding, Uint8List.sublistView(d, at, end));
    final when = Duration(milliseconds: _be32(d, after));
    at = after + 4;
    final words = text.replaceAll(RegExp(r'[\r\n]+'), '');
    final starts = lines.isEmpty || text.startsWith('\n') || text.startsWith('\r');
    if (starts || lines.last.text.endsWith('\u0001')) {
      if (lines.isNotEmpty) lines.last = LyricLine(lines.last.at, lines.last.text.replaceAll('\u0001', ''));
      lines.add(LyricLine(when, words));
    } else {
      // Syllabe : elle complète la ligne en cours.
      lines.last = LyricLine(lines.last.at, lines.last.text + words);
    }
    if (text.endsWith('\n')) lines.last = LyricLine(lines.last.at, '${lines.last.text}\u0001');
  }
  if (lines.isEmpty) return null;
  // Sans retour à la ligne nulle part, chaque entrée est une ligne entière.
  if (lines.length == 1) return _entriesAsLines(d, wide, encoding);
  return lines.map((l) => '${stamp(l.at)}${l.text.replaceAll('\u0001', '').trim()}').join('\n');
}

String? _entriesAsLines(Uint8List d, bool wide, int encoding) {
  final out = <String>[];
  var at = 6;
  int endOf(int from) {
    var i = from;
    while (i + (wide ? 1 : 0) < d.length && !(d[i] == 0 && (!wide || d[i + 1] == 0))) {
      i += wide ? 2 : 1;
    }
    return i;
  }

  at = endOf(at) + (wide ? 2 : 1);
  while (at < d.length) {
    final end = endOf(at), after = end + (wide ? 2 : 1);
    if (after + 4 > d.length) break;
    final text = _decode(encoding, Uint8List.sublistView(d, at, end)).trim();
    out.add('${stamp(Duration(milliseconds: _be32(d, after)))}$text');
    at = after + 4;
  }
  return out.isEmpty ? null : out.join('\n');
}

String? _genre(String raw) {
  final out = <String>[];
  for (final part in raw.split('; ')) {
    var rest = part.trim();
    final codes = RegExp(r'^\((\d{1,3})\)');
    String? named;
    for (var m = codes.firstMatch(rest); m != null; m = codes.firstMatch(rest)) {
      named ??= _genreName(int.parse(m.group(1)!));
      rest = rest.substring(m.end).trim();
    }
    if (RegExp(r'^\d{1,3}$').hasMatch(rest)) rest = _genreName(int.parse(rest)) ?? '';
    final g = rest.isNotEmpty ? rest : named;
    if (g != null && !out.contains(g)) out.add(g);
  }
  return out.isEmpty ? null : out.join('; ');
}

String? _genreName(int i) => i >= 0 && i < _genres.length ? _genres[i] : null;

const _genres = [
  'Blues', 'Classic Rock', 'Country', 'Dance', 'Disco', 'Funk', 'Grunge', 'Hip-Hop', 'Jazz', 'Metal', //
  'New Age', 'Oldies', 'Other', 'Pop', 'R&B', 'Rap', 'Reggae', 'Rock', 'Techno', 'Industrial',
  'Alternative', 'Ska', 'Death Metal', 'Pranks', 'Soundtrack', 'Euro-Techno', 'Ambient', 'Trip-Hop', 'Vocal', 'Jazz+Funk',
  'Fusion', 'Trance', 'Classical', 'Instrumental', 'Acid', 'House', 'Game', 'Sound Clip', 'Gospel', 'Noise',
  'Alternative Rock', 'Bass', 'Soul', 'Punk', 'Space', 'Meditative', 'Instrumental Pop', 'Instrumental Rock', 'Ethnic', 'Gothic',
  'Darkwave', 'Techno-Industrial', 'Electronic', 'Pop-Folk', 'Eurodance', 'Dream', 'Southern Rock', 'Comedy', 'Cult', 'Gangsta',
  'Top 40', 'Christian Rap', 'Pop/Funk', 'Jungle', 'Native US', 'Cabaret', 'New Wave', 'Psychedelic', 'Rave', 'Showtunes',
  'Trailer', 'Lo-Fi', 'Tribal', 'Acid Punk', 'Acid Jazz', 'Polka', 'Retro', 'Musical', 'Rock & Roll', 'Hard Rock',
];

// --- Fin de fichier : APEv2 et ID3v1 ----------------------------------------

void _readTail(_Source src, AudioTags t) {
  var end = src.length;
  Uint8List? v1;
  if (end >= 128) {
    final d = src.read(end - 128, 128);
    if (d[0] == 0x54 && d[1] == 0x41 && d[2] == 0x47) {
      v1 = d;
      end -= 128;
    }
  }
  if (end >= 32) {
    final f = src.read(end - 32, 32);
    if (latin1.decode(Uint8List.sublistView(f, 0, 8)) == 'APETAGEX') {
      final size = _le32(f, 12), n = _le32(f, 16);
      if (size > 32 && size <= end && size < 64 << 20) {
        _guard(() => _ape(src.read(end - size, size - 32), n, t));
      }
    }
  }
  if (v1 == null) return;
  String text(int at, int n) {
    final part = Uint8List.sublistView(v1!, at, at + n);
    final stop = part.indexOf(0);
    return _decode(0, stop < 0 ? part : Uint8List.sublistView(part, 0, stop)).trim();
  }

  String? some(String s) => s.isEmpty ? null : s;
  t.title ??= some(text(3, 30));
  t.artist ??= some(text(33, 30));
  t.album ??= some(text(63, 30));
  t.year ??= _yearOf(text(93, 4));
  if (v1[125] == 0 && v1[126] != 0) t.trackNo ??= v1[126];
  if (v1[127] != 12) t.genre ??= _genreName(v1[127]);
}

void _ape(Uint8List d, int n, AudioTags t) {
  var at = 0;
  for (var i = 0; i < n && at + 9 < d.length; i++) {
    final size = _le32(d, at), flags = _le32(d, at + 4);
    at += 8;
    final stop = d.indexOf(0, at);
    if (stop < 0 || size < 0 || stop + 1 + size > d.length) return;
    final key = latin1.decode(Uint8List.sublistView(d, at, stop));
    final value = Uint8List.sublistView(d, stop + 1, stop + 1 + size);
    at = stop + 1 + size;
    final kind = (flags >> 1) & 3;
    if (kind == 0) {
      _named(t, key, utf8.decode(value, allowMalformed: true).replaceAll('\u0000', '; '));
    } else if (kind == 1 && key.toLowerCase() == 'cover art (front)') {
      final name = value.indexOf(0);
      if (name >= 0) t._offerCover(Uint8List.fromList(Uint8List.sublistView(value, name + 1)), 3);
    }
  }
}

// --- Trames MPEG : durée et débit -------------------------------------------

const _rates1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
const _rates2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];
const _hertz = [44100, 48000, 32000];

class _Mpeg {
  const _Mpeg(this.size, this.samples, this.hertz, this.kbps, this.side);

  final int size, samples, hertz, kbps, side;
}

_Mpeg? _mpegHeader(Uint8List d, int i) {
  if (i + 4 > d.length || d[i] != 0xff || d[i + 1] & 0xe0 != 0xe0) return null;
  final version = (d[i + 1] >> 3) & 3, layer = (d[i + 1] >> 1) & 3;
  // Couche 3 uniquement : c'est elle qui fait un MP3.
  if (version == 1 || layer != 1) return null;
  final rate = d[i + 2] >> 4, freq = (d[i + 2] >> 2) & 3;
  if (rate == 0 || rate == 15 || freq == 3) return null;
  final one = version == 3;
  final hertz = _hertz[freq] ~/ (one ? 1 : (version == 2 ? 2 : 4));
  final kbps = (one ? _rates1 : _rates2)[rate];
  final samples = one ? 1152 : 576;
  final mono = d[i + 3] >> 6 == 3;
  final size = samples * 125 * kbps ~/ hertz + ((d[i + 2] >> 1) & 1);
  return _Mpeg(size, samples, hertz, kbps, one ? (mono ? 17 : 32) : (mono ? 9 : 17));
}

bool _readMpeg(_Source src, int start, AudioTags t) {
  // Première trame : deux en-têtes cohérents à la suite.
  const window = 256 * 1024;
  final head = src.read(start, window);
  var first = -1;
  _Mpeg? h;
  for (var i = 0; i + 4 <= head.length; i++) {
    final a = _mpegHeader(head, i);
    if (a == null) continue;
    final b = _mpegHeader(head, i + a.size);
    final alone = start + i + a.size >= src.length - 256;
    if ((b != null && b.hertz == a.hertz && b.samples == a.samples) || (alone && first < 0 && i < 4096)) {
      first = i;
      h = a;
      break;
    }
  }
  if (h == null) return false;
  t.sampleRate = h.hertz;

  int? frames;
  final info = first + 4 + h.side;
  if (info + 12 <= head.length) {
    final mark = latin1.decode(Uint8List.sublistView(head, info, info + 4));
    if ((mark == 'Xing' || mark == 'Info') && head[info + 7] & 1 != 0) frames = _be32(head, info + 8);
  }
  final vbri = first + 36;
  if (frames == null && vbri + 18 <= head.length) {
    if (latin1.decode(Uint8List.sublistView(head, vbri, vbri + 4)) == 'VBRI') frames = _be32(head, vbri + 14);
  }
  final audio = src.length - start - first;
  if (frames != null && frames > 0) {
    // Un en-tête recopié d'un autre fichier donnerait une durée absurde.
    final seconds = frames * h.samples / h.hertz;
    final kbps = audio * 8 / 1000 / seconds;
    if (kbps > 6 && kbps < 400) {
      t.duration = Duration(microseconds: (seconds * 1e6).round());
      t.bitrate = kbps.round();
      return true;
    }
  }
  _walk(src, start + first, h, t);
  return true;
}

/// Sans en-tête de durée fiable, on compte toutes les trames.
void _walk(_Source src, int start, _Mpeg like, AudioTags t) {
  const chunk = 1 << 20;
  var at = start, frames = 0, lost = 0;
  var base = start;
  var buf = src.read(base, chunk);
  while (at + 4 <= src.length) {
    if (at + 4 > base + buf.length) {
      base = at;
      buf = src.read(base, chunk);
      if (buf.length < 4) break;
    }
    final h = _mpegHeader(buf, at - base);
    if (h == null || h.hertz != like.hertz || h.samples != like.samples) {
      at++;
      if (++lost > 1 << 20) break;
      continue;
    }
    frames++;
    at += h.size;
  }
  final seconds = frames * like.samples / like.hertz;
  t.duration = Duration(microseconds: (seconds * 1e6).round());
  if (seconds > 0) t.bitrate = ((src.length - start) * 8 / 1000 / seconds).round();
}
