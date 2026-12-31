import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/core/hlc.dart';
import 'package:fourmusic/core/text.dart';
import 'package:fourmusic/import/filename.dart';
import 'package:fourmusic/lyrics/lrc.dart';

void main() {
  group('textes', () {
    test('la recherche ignore accents, majuscules et ponctuation', () {
      expect(fold("L'Été d'août"), 'l ete d aout');
      expect(fold('  Cœur — Façade !! '), 'coeur facade');
      expect(fold('Björk & Sigur Rós'), 'bjork sigur ros');
      expect(fold('e\u0301te\u0301'), 'ete');
      expect(fold('東京 タワー'), '東京 タワー');
      expect(containsWords(fold('Dernier métro Tram Orange'), 'METRO tram'), isTrue);
      expect(containsWords(fold('Dernier métro'), 'zzz'), isFalse);
      expect(containsWords('nimporte quoi', '  '), isTrue);
    });

    test('durées, tailles et nombres', () {
      expect(clock(const Duration(minutes: 3, seconds: 48)), '3:48');
      expect(clock(const Duration(hours: 1, minutes: 2, seconds: 9)), '1:02:09');
      expect(clock(const Duration(seconds: -3)), '0:00');
      expect(span(const Duration(seconds: 40)), '40 s');
      expect(span(const Duration(minutes: 31)), '31 min');
      expect(span(const Duration(hours: 6, minutes: 45)), '6 h 45');
      expect(span(const Duration(minutes: 59, seconds: 50)), '1 h');
      expect(bytes(41300000), '41 Mo');
      expect(bytes(1230000000), '1,2 Go');
      expect(bytes(3000000000), '3 Go');
      expect(bytes(999999), '1 Mo');
      expect(bytes(12), '12 o');
      expect(count(1, 'titre'), '1 titre');
      expect(count(0, 'titre'), '0 titre');
      expect(count(1200, 'titre'), '1\u202f200 titres');
    });

    test('dates relatives', () {
      final now = DateTime(2026, 12, 31, 10);
      expect(ago(now.subtract(const Duration(seconds: 5)), now), "à l'instant");
      expect(ago(now.subtract(const Duration(minutes: 4)), now), 'il y a 4 min');
      expect(ago(now.subtract(const Duration(hours: 3)), now), 'il y a 3 h');
      expect(ago(DateTime(2026, 12, 30, 23), now), 'hier');
      expect(ago(DateTime(2026, 12, 28), now), 'lundi');
      expect(ago(DateTime(2026, 3, 1), now), '1er mars');
      expect(ago(DateTime(2025, 3, 12), now), '12 mars 2025');
    });

    test('classement sans article ni accent', () {
      final names = ['Zoé', 'The Beatles', 'Élan', 'Le verger', 'Abeille'];
      names.sort(compareNames);
      expect(names, ['Abeille', 'The Beatles', 'Élan', 'Le verger', 'Zoé']);
      expect(sortKey('Les'), 'les');
    });

    test('artistes invités', () {
      expect(mainArtist('Nora Lindène feat. Duo Carbone'), 'Nora Lindène');
      expect(mainArtist('Tram Orange (ft. Petit Large)'), 'Tram Orange');
      expect(mainArtist('Earth, Wind & Fire'), 'Earth, Wind & Fire');
      expect(allArtists('Nora feat. Ana, Bob & Cid'), ['Nora', 'Ana', 'Bob', 'Cid']);
      expect(allArtists('Simon & Garfunkel'), ['Simon & Garfunkel']);
      expect(allArtists('Ana; Bob'), ['Ana', 'Bob']);
    });
  });

  group('horloge de synchro', () {
    test('avance toujours, même si l\'heure recule', () {
      var now = 1000;
      final clock = HlcClock('aa', now: () => now);
      final a = clock.next(), b = clock.next();
      now = 500;
      final c = clock.next();
      expect([a, b, c], [a, b, c]..sort());
      expect({a, b, c}.length, 3);
    });

    test('passe après une date reçue, sauf si elle est absurde', () {
      final clock = HlcClock('aa', now: () => 1000);
      clock.observe(const Hlc(5000, 3, 'bb').toString());
      expect(Hlc.parse(clock.next()).compareTo(const Hlc(5000, 3, 'bb')), greaterThan(0));
      final far = const Duration(days: 400).inMilliseconds;
      clock.observe(Hlc(far, 0, 'bb').toString());
      expect(Hlc.parse(clock.next()).millis, lessThan(far));
    });

    test('reprend après un redémarrage', () {
      final first = HlcClock('aa', now: () => 1000)..next();
      final last = first.next();
      final again = HlcClock('aa', now: () => 900, last: last);
      expect(again.next().compareTo(last), greaterThan(0));
    });
  });

  group('paroles .lrc', () {
    test('format courant', () {
      final l = parseLyrics('[ti:Marée basse]\r\n[00:08.00]La mer\r\n[00:13.5]Elle\r\n[01:02.345]Fin');
      expect(l.synced, isTrue);
      expect(l.tags['ti'], 'Marée basse');
      expect(l.lines.map((e) => e.at.inMilliseconds), [8000, 13500, 62345]);
      expect(l.indexAt(const Duration(seconds: 7)), -1);
      expect(l.indexAt(const Duration(seconds: 8)), 0);
      expect(l.indexAt(const Duration(seconds: 40)), 1);
      expect(l.indexAt(const Duration(hours: 1)), 2);
    });

    test('refrain à plusieurs instants, ordre rétabli', () {
      final l = parseLyrics('[00:30.00][00:10.00]Refrain\n[00:20.00]Couplet');
      expect(l.lines.map((e) => e.text), ['Refrain', 'Couplet', 'Refrain']);
    });

    test('offset, instants par mot, silences', () {
      final l = parseLyrics('[offset:+500]\n[00:01.00]<00:01.00>Un <00:01.50>mot\n[00:03.00]\n[00:04.00]\n[00:05.00]Fin');
      expect(l.lines.map((e) => e.at.inMilliseconds), [500, 2500, 4500]);
      expect(l.lines.first.text, 'Un mot');
      expect(l.lines[1].text, '');
    });

    test('texte sans instant', () {
      final l = parseLyrics('\n\nUne ligne\n\nUne autre\n');
      expect(l.synced, isFalse);
      expect(l.plainText, 'Une ligne\n\nUne autre');
      expect(l.indexAt(const Duration(seconds: 3)), -1);
      expect(parseLyrics('').isEmpty, isTrue);
    });

    test('écriture puis relecture', () {
      const source = '[00:08.00]La mer\n[61:02.34]Tard';
      expect(parseLyrics(parseLyrics(source).encode()).lines, parseLyrics(source).lines);
    });

    test('encodages', () {
      const text = 'Été, cœur';
      expect(decodeText(Uint8List.fromList(utf8.encode(text))), text);
      expect(decodeText(Uint8List.fromList([0xef, 0xbb, 0xbf, ...utf8.encode(text)])), text);
      expect(decodeText(Uint8List.fromList([0xc9, 0x74, 0xe9, 0x2c, 0x20, 0x63, 0x9c, 0x75, 0x72])), text);
      final le = <int>[0xff, 0xfe], be = <int>[0xfe, 0xff], bare = <int>[];
      for (final c in text.codeUnits) {
        le.addAll([c & 0xff, c >> 8]);
        be.addAll([c >> 8, c & 0xff]);
        bare.addAll([c & 0xff, c >> 8]);
      }
      expect(decodeText(Uint8List.fromList(le)), text);
      expect(decodeText(Uint8List.fromList(be)), text);
    });
  });

  group('noms de fichiers', () {
    void check(String name, String title, {String? artist, int? track}) {
      final g = guessFromName(name);
      expect((g.title, g.artist, g.trackNo), (title, artist, track), reason: name);
    }

    test('formes courantes', () {
      check('Petit Large - Marée basse.flac', 'Marée basse', artist: 'Petit Large');
      check('03 maree basse.flac', 'maree basse', track: 3);
      check('03 - Marée basse.mp3', 'Marée basse', track: 3);
      check('3. Marée basse.mp3', 'Marée basse', track: 3);
      check('1-04 Marée basse.mp3', 'Marée basse', track: 4);
      check('Petit Large - Rivages - 03 - Marée basse.mp3', 'Marée basse', artist: 'Petit Large', track: 3);
      check('03 - Petit Large - Marée basse.mp3', 'Marée basse', artist: 'Petit Large', track: 3);
      check('petit_large_-_maree_basse.mp3', 'maree basse', artist: 'petit large');
      check(r'C:\Musique\piste_03.flac', 'piste 03');
    });

    test('titres qui commencent par un nombre', () {
      check('99 Luftballons.mp3', '99 Luftballons');
      check('7 rings.mp3', '7 rings');
      check('Nena - 99 Luftballons.mp3', '99 Luftballons', artist: 'Nena');
    });

    test('mentions inutiles retirées', () {
      check('Petit Large - Marée basse (Official Video) [dQw4w9WgXcQ].mp3', 'Marée basse', artist: 'Petit Large');
      check('Petit Large - Marée basse (Live).mp3', 'Marée basse (Live)', artist: 'Petit Large');
      check('Marée basse (1).mp3', 'Marée basse');
      check('.mp3', 'Sans titre');
    });
  });
}
