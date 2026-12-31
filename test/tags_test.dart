import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/import/tags.dart';
import 'package:fourmusic/lyrics/lrc.dart';

AudioTags read(String name) => readTags(File('test/fixtures/$name'))!;

void main() {
  void nearly(Duration d, int seconds) => expect(d.inMilliseconds, inInclusiveRange(seconds * 1000 - 60, seconds * 1000 + 120));

  for (final name in ['v23.mp3', 'v24.mp3', 'complet.flac']) {
    test('tout est lu dans $name', () {
      final t = read(name);
      expect(t.kind, name.endsWith('flac') ? 'flac' : 'mp3');
      expect(t.title, 'Marée basse');
      expect(t.artist, 'Petit Large');
      expect(t.album, 'Rivages');
      expect(t.albumArtist, 'Petit Large');
      expect(t.genre, 'Chanson');
      expect((t.year, t.trackNo, t.discNo), (2024, 3, 1));
      expect(imageExtension(t.cover!), 'png');
      expect(t.sampleRate, 44100);
      nearly(t.duration, 2);
    });
  }

  test('FLAC : paroles calées et volume', () {
    final t = read('complet.flac');
    final l = parseLyrics(t.lyrics!);
    expect(l.synced, isTrue);
    expect(l.lines.map((e) => e.text), ['Un', 'Deux']);
    expect(t.gain, -7.25);
  });

  test('ID3v1 seul', () {
    final t = read('v1.mp3');
    expect((t.title, t.artist, t.album), ('Marée basse', 'Petit Large', 'Rivages'));
    expect((t.year, t.trackNo), (2024, 3));
  });

  test('durée sans en-tête, en débit variable et en mono', () {
    for (final name in ['nu.mp3', 'vbr.mp3', 'mono.mp3']) {
      final t = read(name);
      expect(t.title, isNull, reason: name);
      nearly(t.duration, 3);
    }
    expect(read('nu.mp3').bitrate, inInclusiveRange(31, 33));
    expect(read('mono.mp3').sampleRate, 22050);
  });

  test('vieux tags : accents, compilation, paroles, volume, identifiant', () {
    final t = read('ancien.mp3');
    expect((t.title, t.artist, t.album), ('Été d’août', 'Nora', 'Été 2019'));
    expect(t.albumArtist, 'Divers artistes');
    expect((t.genre, t.year, t.trackNo), ('Rock', 2019, 7));
    expect(t.gain, -3.4);
    expect(t.recordingId, '8f3471b5-7e6a-48da-86a9-c1c07a0f47ae');
    final l = parseLyrics(t.lyrics!);
    expect(l.synced, isTrue);
    expect(l.lines.length, 3);
    expect(l.lines.last, const LyricLine(Duration(milliseconds: 2500), 'Troisième ligne'));
    expect(t.cover, isNotNull);
  });

  test('tailles mal écrites et artistes multiples', () {
    final t = read('tailles.mp3');
    expect(t.title, startsWith('Un titre assez long'));
    expect(t.artist, 'Nora; Duo Zénith');
  });

  test('bloc désynchronisé', () {
    final t = read('desync.mp3');
    expect((t.title, t.artist), ('Désynchronisé ÿ', 'Nora'));
  });

  test('tags APE', () {
    final t = read('ape.mp3');
    expect((t.title, t.artist, t.album), ('Depuis APE', 'Nora', 'Fin de fichier'));
    expect((t.year, t.trackNo), (2011, 4));
    nearly(t.duration, 3);
  });

  test('FLAC précédé d\'un bloc ID3', () {
    final t = read('id3.flac');
    expect((t.kind, t.title), ('flac', 'Titre ID3'));
    nearly(t.duration, 2);
  });

  test('tags coupés net : le reste est gardé', () {
    final t = read('abime.mp3');
    expect(t.title, 'Coupé');
    nearly(t.duration, 3);
  });

  test('ce qui n\'est pas de la musique est refusé', () {
    final dir = Directory.systemTemp.createTempSync('fourmusic');
    addTearDown(() => dir.deleteSync(recursive: true));
    File file(String name, List<int> data) => File('${dir.path}/$name')..writeAsBytesSync(data);
    expect(readTags(file('vide.mp3', [])), isNull);
    expect(readTags(file('texte.mp3', ('Ceci est une liste de courses.\n' * 200).codeUnits)), isNull);
    expect(readTags(file('image.mp3', File('test/fixtures/pochette.png').readAsBytesSync())), isNull);
    expect(readTags(file('zeros.mp3', List.filled(5000, 0))), isNull);
    expect(readTags(file('ff.mp3', List.filled(5000, 0xff))), isNull);
  });

  test('le fichier lu n\'est jamais modifié', () {
    final f = File('test/fixtures/v23.mp3');
    final before = f.readAsBytesSync(), date = f.lastModifiedSync();
    readTags(f);
    expect(f.readAsBytesSync(), before);
    expect(f.lastModifiedSync(), date);
  });
}
