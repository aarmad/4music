/// Prépare et signe une version de 4music.
///
///     dart run tool/version.dart cle <dossier des clés>
///     dart run tool/version.dart signer <dossier des clés> <dossier> "Ce qui change" ...
///
/// La première commande crée la clé et affiche sa partie publique, à copier
/// dans `lib/update/updater.dart`. La seconde décrit les fichiers à publier et
/// signe la description. La clé privée reste hors du projet.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';

Future<void> main(List<String> args) async {
  switch (args) {
    case ['cle', final folder]:
      await _create(folder);
    case ['signer', final keys, final folder, ...final notes]:
      await _sign(keys, folder, notes);
    default:
      stderr.writeln('Usage : cle <dossier> | signer <dossier des clés> <dossier> [notes]');
      exitCode = 64;
  }
}

File _keyFile(String folder) => File('$folder/mise-a-jour.cle');

Future<void> _create(String folder) async {
  final file = _keyFile(folder);
  if (file.existsSync()) {
    // Une autre clé couperait les appareils déjà installés des mises à jour.
    stderr.writeln('La clé existe déjà, elle est gardée.');
  } else {
    final pair = await Ed25519().newKeyPair();
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(base64Encode(await pair.extractPrivateKeyBytes()));
  }
  final pair = await Ed25519().newKeyPairFromSeed(base64Decode(file.readAsStringSync().trim()));
  stdout.writeln(base64Encode((await pair.extractPublicKey()).bytes));
}

Future<void> _sign(String keys, String folder, List<String> notes) async {
  final spec = File('pubspec.yaml').readAsStringSync();
  final found = RegExp(r'^version: (\d+\.\d+\.\d+)\+(\d+)', multiLine: true).firstMatch(spec)!;
  final version = found.group(1)!, build = int.parse(found.group(2)!);
  final files = <String, Object>{};
  for (final (system, name) in [('android', '4music-$version.apk'), ('windows', '4music-$version-windows.exe')]) {
    final f = File('$folder/$name');
    if (!f.existsSync()) {
      stderr.writeln('Absent : $name');
      continue;
    }
    files[system] = {'name': name, 'size': f.lengthSync(), 'sha256': (await sha256.bind(f.openRead()).first).toString()};
  }
  final json = utf8.encode('${const JsonEncoder.withIndent('  ').convert({
        'format': 1,
        'version': version,
        'build': build,
        'notes': notes,
        'files': files,
      })}\n');
  final pair = await Ed25519().newKeyPairFromSeed(base64Decode(_keyFile(keys).readAsStringSync().trim()));
  final signature = await Ed25519().sign(json, keyPair: pair);
  File('$folder/4music-update.json').writeAsBytesSync(json);
  File('$folder/4music-update.json.sig').writeAsStringSync(base64Encode(signature.bytes));
  stdout.writeln('4music $version ($build) : ${files.keys.join(', ')}');
}
