/// Mise à jour automatique, contre un faux serveur sur ce PC.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/core/paths.dart';
import 'package:fourmusic/data/database.dart';
import 'package:fourmusic/data/prefs.dart';
import 'package:fourmusic/update/updater.dart';

late HttpServer server;
late Directory dir;
late AppDatabase db;
late Prefs prefs;
late SimpleKeyPair pair;
late String key;

/// Ce que sert le faux dépôt, et ce qu'on lui a demandé.
final files = <String, List<int>>{};
final asked = <String>[];

/// Coupe les réponses au bout de tant d'octets, une fois par valeur.
final cuts = <int>[];

Future<void> publish({String version = '1.1.0', int build = 2, List<int>? file, String? name, SimpleKeyPair? by, Map<String, Object?>? extra}) async {
  final body = file ?? List.generate(300000, (i) => i * 7 & 255);
  final n = name ?? '4music-$version.apk';
  final json = utf8.encode(jsonEncode({
    'format': 1,
    'version': version,
    'build': build,
    'notes': ['Des paroles plus rapides'],
    'files': {
      'android': {'name': n, 'size': body.length, 'sha256': sha256.convert(body).toString(), ...?extra},
    },
  }));
  final signature = await Ed25519().sign(json, keyPair: by ?? pair);
  files
    ..['/latest/download/$manifestName'] = json
    ..['/latest/download/$manifestName.sig'] = utf8.encode(base64Encode(signature.bytes))
    ..['/download/v$version/$n'] = body;
}

final installed = <(String, bool)>[];

Updater open({int build = 1, bool metered = false}) => Updater(
      paths: AppPaths(dir),
      prefs: prefs,
      version: '1.0.0',
      build: build,
      system: 'android',
      home: 'http://127.0.0.1:${server.port}',
      key: key,
      metered: () async => metered,
      install: (file, {required relaunch}) async => installed.add((file.path.split(RegExp(r'[\\/]')).last, relaunch)),
    );

void main() {
  setUp(() async {
    files.clear();
    asked.clear();
    cuts.clear();
    installed.clear();
    pair = await Ed25519().newKeyPair();
    key = base64Encode((await pair.extractPublicKey()).bytes);
    dir = Directory.systemTemp.createTempSync('fourmusic');
    db = AppDatabase.memory();
    prefs = Prefs(db);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final range = r.headers.value('range');
      asked.add('${r.uri.path}${range == null ? '' : ' $range'}');
      final body = files[r.uri.path], out = r.response;
      if (body == null) {
        out.statusCode = 404;
        await out.close();
        return;
      }
      final from = range == null ? 0 : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
      if (from > 0) out.statusCode = 206;
      out.contentLength = body.length - from;
      if (body.length > 10000 && cuts.isNotEmpty) {
        final end = min(body.length, from + cuts.removeAt(0));
        final socket = await out.detachSocket();
        socket.add(body.sublist(from, end));
        await socket.flush();
        socket.destroy();
        return;
      }
      out.add(body.sublist(from));
      await out.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('rien de publié, ou déjà à jour', () async {
    final u = open();
    await u.check();
    expect(u.phase, UpdatePhase.current);
    await publish(build: 1);
    await u.check();
    expect(u.phase, UpdatePhase.current);
    u.dispose();
  });

  test('télécharge, vérifie puis installe', () async {
    await publish();
    final u = open();
    await u.check();
    expect((u.phase, u.release!.version, u.release!.notes.single), (UpdatePhase.ready, '1.1.0', 'Des paroles plus rapides'));
    await u.apply(relaunch: false);
    expect(installed, [('4music-1.1.0.apk', false)]);
    u.dispose();
  });

  test('reprend là où la connexion est tombée', () async {
    await publish();
    cuts.addAll([90000, 50000]);
    final u = open();
    await u.check();
    expect(u.phase, UpdatePhase.ready);
    final parts = asked.where((a) => a.contains('.apk')).toList();
    expect(parts.length, 3);
    expect(parts[1], contains('bytes='));
    u.dispose();
  });

  test('refuse une description que l\'auteur n\'a pas signée', () async {
    await publish(by: await Ed25519().newKeyPair());
    final u = open();
    await u.check();
    expect((u.phase, u.error), (UpdatePhase.failed, 'Version refusée'));
    expect(asked.any((a) => a.contains('.apk')), isFalse);
    u.dispose();
  });

  test('refuse un fichier modifié', () async {
    await publish();
    files['/download/v1.1.0/4music-1.1.0.apk'] = List.of(files['/download/v1.1.0/4music-1.1.0.apk']!)..[1234] ^= 1;
    final u = open();
    await u.check(byHand: true);
    expect((u.phase, u.error), (UpdatePhase.failed, 'Fichier refusé'));
    await u.apply();
    expect(installed, isEmpty);
    u.dispose();
  });

  test('refuse un fichier changé après le téléchargement', () async {
    await publish();
    final u = open();
    await u.check();
    File('${dir.path}/maj/4music-1.1.0.apk').writeAsBytesSync([1, 2, 3]);
    await u.apply();
    expect((u.phase, installed.length), (UpdatePhase.failed, 0));
    u.dispose();
  });

  test('refuse un nom de fichier qui sort du dossier', () async {
    await publish(name: '4music-../../x.apk');
    final u = open();
    await u.check(byHand: true);
    expect((u.phase, u.error), (UpdatePhase.failed, 'Version refusée'));
    u.dispose();
  });

  test('retrouve une version prête après un redémarrage', () async {
    await publish();
    final u = open();
    await u.check();
    u.dispose();
    asked.clear();
    final again = open();
    await again.start();
    expect(again.phase, UpdatePhase.ready);
    expect(asked, isEmpty);
    again.dispose();
    // Une fois installée, ses fichiers partent.
    final after = open(build: 2);
    files.clear();
    await after.start();
    expect(after.phase, UpdatePhase.current);
    expect(Directory('${dir.path}/maj').existsSync(), isFalse);
    after.dispose();
  });

  test('en 4G, attend un accord ; sans réseau, ne dit rien', () async {
    await publish();
    final u = open(metered: true);
    await u.check();
    expect(u.phase, UpdatePhase.found);
    await u.download();
    expect(u.phase, UpdatePhase.ready);
    u.dispose();
    final off = open();
    await server.close(force: true);
    await off.check();
    expect(off.phase, UpdatePhase.idle);
    await off.check(byHand: true);
    expect((off.phase, off.error), (UpdatePhase.failed, 'Connexion interrompue'));
    off.dispose();
  });
}
