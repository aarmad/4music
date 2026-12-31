import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/infos/analyse.dart';
import 'package:path/path.dart' as p;

/// Écrit un FLAC sans compression : assez pour des sons de synthèse connus.
Uint8List flac(int rate, List<Int16List> channels) {
  final out = BytesBuilder(), total = channels.first.length, count = channels.length;
  const block = 4096;
  final info = _Bits()
    ..put(block, 16)
    ..put(block, 16)
    ..put(0, 24)
    ..put(0, 24)
    ..put(rate, 20)
    ..put(count - 1, 3)
    ..put(15, 5)
    ..put(total ~/ 65536 ~/ 65536, 4)
    ..put(total % 4294967296, 32);
  for (var i = 0; i < 16; i++) {
    info.put(0, 8);
  }
  out
    ..add(ascii.encode('fLaC'))
    ..add([0x80, 0, 0, 34])
    ..add(info.done());
  for (var start = 0, n = 0; start < total; start += block, n++) {
    final size = math.min(block, total - start);
    final frame = _Bits()
      ..put(0x3ffe, 14)
      ..put(0, 2)
      ..put(7, 4) // taille du bloc sur 16 bits
      ..put(0, 4)
      ..put(count - 1, 4)
      ..put(4, 3)
      ..put(0, 1);
    for (final b in utf8.encode(String.fromCharCode(n))) {
      frame.put(b, 8);
    }
    frame.put(size - 1, 16);
    frame.put(_crc(frame.done(), 8, 0x07), 8);
    for (final c in channels) {
      frame.put(2, 8); // échantillons tels quels
      for (var i = 0; i < size; i++) {
        frame.put(c[start + i] & 0xffff, 16);
      }
    }
    frame.put(_crc(frame.done(), 16, 0x8005), 16);
    out.add(frame.done());
  }
  return out.takeBytes();
}

class _Bits {
  final _bytes = BytesBuilder();
  int _kept = 0, _size = 0;

  void put(int value, int bits) {
    for (var i = bits - 1; i >= 0; i--) {
      _kept = _kept << 1 | (value >> i & 1);
      if (++_size == 8) {
        _bytes.addByte(_kept);
        _kept = _size = 0;
      }
    }
  }

  Uint8List done() => _bytes.toBytes();
}

int _crc(Uint8List data, int bits, int poly) {
  var c = 0;
  final top = 1 << (bits - 1), mask = (1 << bits) - 1;
  for (final b in data) {
    c ^= b << (bits - 8);
    for (var i = 0; i < 8; i++) {
      c = (c & top != 0 ? c << 1 ^ poly : c << 1) & mask;
    }
  }
  return c;
}

/// Une petite mélodie : quatre notes par seconde, avec leurs harmoniques.
Int16List tune(int rate, int seconds, {double level = .3, int seed = 7}) {
  final random = math.Random(seed), out = Int16List(rate * seconds);
  final notes = [for (var i = 0; i < seconds * 4; i++) 220 * math.pow(2, random.nextInt(24) / 12).toDouble()];
  for (var i = 0; i < out.length; i++) {
    final t = i / rate, f = notes[i * 4 ~/ rate], x = t * 4 % 1;
    var v = 0.0;
    for (var h = 1; h < 5; h++) {
      v += math.sin(2 * math.pi * f * h * t) / h;
    }
    out[i] = (v * math.exp(-x * 2) * level * 16000).round();
  }
  return out;
}

Int16List sine(int rate, int seconds, double decibels, [double f = 1000]) => Int16List.fromList(
    [for (var i = 0; i < rate * seconds; i++) (32767 * math.pow(10, decibels / 20) * math.sin(2 * math.pi * f * i / rate)).round()]);

/// Empreinte dépliée : un nombre de 32 bits par huitième de seconde.
List<int> unfold(String print) {
  final data = base64Url.decode(base64Url.normalize(print));
  final size = data[1] << 16 | data[2] << 8 | data[3];
  final bits = [for (final b in data.skip(4)) for (var i = 0; i < 8; i++) b >> i & 1];
  int read(int at, int n) => [for (var i = 0; i < n; i++) if (at + i < bits.length) bits[at + i] << i].fold(0, (a, b) => a | b);
  final normal = <int>[];
  var at = 0;
  for (var done = 0; done < size; at += 3) {
    normal.add(read(at, 3));
    if (normal.last == 0) done++;
  }
  at = (at + 7) ~/ 8 * 8;
  final out = <int>[];
  var x = 0, bit = 0;
  for (var v in normal) {
    if (v == 0) {
      out.add(out.isEmpty ? x : out.last ^ x);
      x = bit = 0;
      continue;
    }
    if (v == 7) {
      v += read(at, 5);
      at += 5;
    }
    x |= 1 << (bit += v) - 1;
  }
  return out;
}

/// Part de bits différents entre deux empreintes.
double distance(List<int> a, List<int> b) {
  final n = math.min(a.length, b.length);
  var d = 0;
  for (var i = 0; i < n; i++) {
    d += (a[i] ^ b[i]).toRadixString(2).replaceAll('0', '').length;
  }
  return d / (32 * n);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('fourmusic é'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Analysis> of(Uint8List data, [String name = 'son.flac']) async {
    final file = File(p.join(dir.path, name))..writeAsBytesSync(data);
    final a = await analyse(file.path, print: true, loudness: true);
    expect(file.readAsBytesSync(), data, reason: 'le fichier est intact');
    return a!;
  }

  test('volume : les valeurs de référence de la norme', () async {
    // Une sinusoïde de 1 kHz à −23 dB sur deux canaux vaut −23 LUFS.
    for (final rate in [44100, 48000, 96000]) {
      final s = sine(rate, 5, -23);
      final a = await of(flac(rate, [s, s]));
      expect(a.loudness, closeTo(-23, .1), reason: '$rate Hz');
      expect(a.gain, closeTo(5, .1));
      expect(a.duration.inMilliseconds, 5000);
    }
    // Un son mono sort des deux enceintes : il vaut le même son en stéréo.
    expect((await of(flac(48000, [sine(48000, 5, -23)]))).loudness, closeTo(-23, .1));
    // Un long silence ne fait pas baisser la mesure.
    final s = sine(48000, 5, -23), quiet = Int16List(48000 * 10)..setAll(0, s);
    expect((await of(flac(48000, [quiet, quiet]))).loudness, closeTo(-23, .5));
    expect((await of(flac(48000, [Int16List(96000)]))).loudness, isNull, reason: 'silence complet');
  });

  test('empreinte : la même à toute fréquence, différente pour un autre air', () async {
    final a = unfold((await of(flac(44100, [tune(44100, 30)]))).print!);
    final b = unfold((await of(flac(48000, [tune(48000, 30), tune(48000, 30)]))).print!);
    final c = unfold((await of(flac(44100, [tune(44100, 30, level: .05)]))).print!);
    final other = unfold((await of(flac(44100, [tune(44100, 30, seed: 8)]))).print!);
    expect(a.length, greaterThan(200));
    expect(distance(a, b), lessThan(.02));
    expect(distance(a, c), lessThan(.05));
    expect(distance(a, other), greaterThan(.25));
  });

  test('vrais fichiers, abîmés ou absents : jamais de plantage', () async {
    final mp3 = await analyse('test/fixtures/vbr.mp3', loudness: true);
    expect(mp3, isNotNull);
    expect(await analyse('test/fixtures/absent.mp3', print: true), isNull);
    expect(await analyse('test/fixtures/pochette.png', print: true, loudness: true), isNull);
    await analyse('test/fixtures/abime.mp3', print: true, loudness: true);
    final whole = flac(44100, [tune(44100, 6)]);
    final cut = await of(Uint8List.sublistView(whole, 0, whole.length ~/ 2));
    expect(cut.duration.inSeconds, closeTo(3, 1));
  });

  // Comparaison avec ffmpeg, sur le PC seulement : REF contient des fichiers
  // et leurs valeurs de référence.
  final ref = Platform.environment['REF'];
  if (ref != null) {
    test('comparaison avec ffmpeg', () async {
      for (final f in Directory(ref).listSync().whereType<File>().where((f) => f.path.endsWith('.ref'))) {
        final [name, loudness, print] = f.readAsStringSync().trim().split('|');
        final watch = Stopwatch()..start();
        final a = (await analyse(p.join(ref, name), print: true, loudness: true))!;
        final x = unfold(a.print!), y = unfold(print);
        stdout.writeln('$name : ${a.loudness?.toStringAsFixed(1)} pour $loudness LUFS ; ${x.length} et ${y.length} valeurs, écart ${(distance(x, y) * 100).toStringAsFixed(1)} % ; ${watch.elapsedMilliseconds} ms');
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
