/// Mises à jour de l'appli, prises dans les versions publiées du dépôt GitHub.
///
/// Rien n'est installé sans deux preuves : la description de la version est
/// signée par l'auteur, et le fichier a exactement l'empreinte annoncée.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart' show Ed25519, KeyPairType, Signature, SimplePublicKey;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../data/prefs.dart';

/// Clé publique. La clé privée, qui signe, ne quitte pas le PC de l'auteur.
const updateKey = 'ioXp/oU5ZM85FEIeUKK3cwncOwacz+bxtAtnLd60dgE=';

/// Page des versions. Les essais compilent avec une autre adresse : sans la
/// clé privée, cela ne permet de rien installer.
const releasesUrl = String.fromEnvironment('RELEASES', defaultValue: 'https://github.com/aarmad/4music/releases');

const manifestName = '4music-update.json';

enum UpdatePhase { idle, checking, current, found, downloading, ready, installing, failed }

/// Une version publiée, pour cet appareil.
class Release {
  const Release({required this.version, required this.build, required this.notes, this.name, this.size = 0, this.hash = ''});

  final String version;
  final int build;

  /// Ce qui change, en quelques lignes.
  final List<String> notes;

  /// Fichier à installer, ou `null` si ce système n'en a pas.
  final String? name;
  final int size;
  final String hash;

  /// Lit la description d'une version, ou rend `null` si elle est mal faite.
  static Release? read(String json, String system) {
    try {
      final m = jsonDecode(json) as Map<String, Object?>;
      final version = m['version'] as String, build = m['build'] as int;
      if (m['format'] != 1 || !RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$').hasMatch(version)) return null;
      final notes = [for (final n in (m['notes'] as List?) ?? const []) '$n'];
      final file = (m['files'] as Map<String, Object?>)[system] as Map<String, Object?>?;
      if (file == null) return Release(version: version, build: build, notes: notes);
      final name = file['name'] as String, size = file['size'] as int, hash = file['sha256'] as String;
      final sound = RegExp(r'^4music-[\w.-]+$').hasMatch(name) && !name.contains('..') && size > 0 && size < 500000000 && RegExp(r'^[0-9a-f]{64}$').hasMatch(hash);
      return sound ? Release(version: version, build: build, notes: notes, name: name, size: size, hash: hash) : null;
    } on Object {
      return null;
    }
  }
}

/// Raison d'un échec, en mots simples.
class _Refused implements Exception {
  const _Refused(this.message);

  final String message;
}

class Updater extends ChangeNotifier {
  Updater({
    required this.paths,
    required this.prefs,
    required this.version,
    required this.build,
    required this.system,
    required this.install,
    this.metered,
    this.home = releasesUrl,
    this.key = updateKey,
    http.Client? client,
  }) : _client = client ?? IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 15));

  final AppPaths paths;
  final Prefs prefs;
  final String version, system, home, key;
  final int build;

  /// Lance l'installation d'un fichier déjà vérifié.
  final Future<void> Function(File file, {required bool relaunch}) install;

  /// Vrai si la connexion est payante au volume.
  final Future<bool> Function()? metered;
  final http.Client _client;

  UpdatePhase phase = UpdatePhase.idle;
  Release? release;
  double progress = 0;
  String? error;
  Timer? _timer;
  bool _closed = false;

  Directory get _dir => Directory(p.join(paths.root.path, 'maj'));
  File get _file => File(p.join(_dir.path, release!.name!));
  String get page => '$home/latest';
  Map<String, String> get _headers => {'User-Agent': '4music/$version'};

  bool get ready => phase == UpdatePhase.ready;
  bool get busy => phase == UpdatePhase.checking || phase == UpdatePhase.downloading || phase == UpdatePhase.installing;

  /// Vérifie maintenant, puis toutes les six heures.
  Future<void> start() async {
    await _restore();
    if (_closed) return;
    _timer = Timer.periodic(const Duration(hours: 6), (_) => unawaited(_tick()));
    await _tick();
  }

  Future<void> _tick() async {
    if (prefs.autoUpdate && !busy && !ready) await check();
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    _client.close();
    super.dispose();
  }

  void _set(UpdatePhase next, {String? error}) {
    phase = next;
    this.error = error;
    if (!_closed) notifyListeners();
  }

  /// Une version téléchargée avant la fermeture est encore bonne.
  Future<void> _restore() async {
    try {
      final json = File(p.join(_dir.path, manifestName)), sig = File('${json.path}.sig');
      if (!json.existsSync()) return;
      final found = await _checked(await json.readAsBytes(), await sig.readAsString());
      if (found == null || found.build <= build || found.name == null) {
        await _dir.delete(recursive: true);
        return;
      }
      release = found;
      if (_file.existsSync() && await _hash(_file) == found.hash) _set(UpdatePhase.ready);
    } on Object {
      // Repris à la prochaine vérification.
    }
  }

  /// Version décrite par [json], seulement si l'auteur l'a signée.
  Future<Release?> _checked(List<int> json, String signature) async {
    final ok = await Ed25519().verify(json, signature: Signature(base64Decode(signature.trim()), publicKey: SimplePublicKey(base64Decode(key), type: KeyPairType.ed25519)));
    return ok ? Release.read(utf8.decode(json), system) : null;
  }

  /// Cherche une version plus récente. [byHand] : demandé par un bouton, donc
  /// les échecs sont montrés et le téléchargement ne regarde pas la connexion.
  Future<void> check({bool byHand = false}) async {
    if (busy) return;
    final before = phase;
    _set(UpdatePhase.checking);
    try {
      final json = await _get('$home/latest/download/$manifestName');
      if (json == null) {
        // Aucune version publiée pour le moment.
        _set(UpdatePhase.current);
        return;
      }
      final sig = await _get('$home/latest/download/$manifestName.sig');
      final Release? found;
      try {
        found = sig == null ? null : await _checked(json, utf8.decode(sig));
      } on FormatException {
        throw const _Refused('Version refusée');
      }
      if (found == null) throw const _Refused('Version refusée');
      if (found.build <= build) {
        release = null;
        _set(UpdatePhase.current);
        return;
      }
      release = found;
      if (found.name == null) {
        _set(UpdatePhase.found);
        return;
      }
      await _dir.create(recursive: true);
      await File(p.join(_dir.path, manifestName)).writeAsBytes(json);
      await File(p.join(_dir.path, '$manifestName.sig')).writeAsBytes(sig!);
      if (byHand || (prefs.autoUpdate && !(await metered?.call() ?? false))) {
        await _download();
      } else {
        _set(UpdatePhase.found);
      }
    } on Object catch (e) {
      final said = _said(e);
      // Une vérification automatique ratée ne dérange personne.
      byHand || said == 'Version refusée' ? _set(UpdatePhase.failed, error: said) : _set(before == UpdatePhase.current ? before : UpdatePhase.idle);
    }
  }

  /// Télécharge la version trouvée.
  Future<void> download() async {
    if (busy || release?.name == null) return;
    try {
      await _download();
    } on Object catch (e) {
      _set(UpdatePhase.failed, error: _said(e));
    }
  }

  static String _said(Object e) => switch (e) {
        _Refused(:final message) => message,
        FileSystemException(osError: OSError(errorCode: 28 || 112 || 39)) => 'Plus de place',
        FileSystemException() => 'Écriture impossible',
        _ => 'Connexion interrompue',
      };

  /// Contenu d'une petite page, ou `null` si elle n'existe pas.
  Future<List<int>?> _get(String url) async {
    final r = await _client.get(Uri.parse(url), headers: _headers).timeout(const Duration(seconds: 25));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200 || r.bodyBytes.length > 200000) throw HttpException('Réponse ${r.statusCode}');
    return r.bodyBytes;
  }

  Future<void> _download() async {
    final r = release!, target = _file, part = File('${target.path}.part');
    progress = 0;
    _set(UpdatePhase.downloading);
    // Les versions d'avant ne servent plus.
    for (final f in _dir.listSync().whereType<File>()) {
      if (!p.basename(f.path).startsWith(manifestName) && f.path != target.path && f.path != part.path) f.deleteSync();
    }
    if (!(target.existsSync() && await _hash(target) == r.hash)) {
      for (var attempt = 0; ; attempt++) {
        try {
          await _fetch('$home/download/v${r.version}/${r.name}', part, r.size);
          break;
        } on FileSystemException {
          rethrow;
        } on _Refused {
          rethrow;
        } on Object {
          // La reprise repart de l'octet où la connexion est tombée.
          if (attempt >= 4 || _closed) rethrow;
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
        }
      }
      if (await _hash(part) != r.hash) {
        part.deleteSync();
        throw const _Refused('Fichier refusé');
      }
      if (target.existsSync()) target.deleteSync();
      part.renameSync(target.path);
    }
    progress = 1;
    _set(UpdatePhase.ready);
  }

  Future<void> _fetch(String url, File part, int size) async {
    var have = part.existsSync() ? part.lengthSync() : 0;
    if (have > size) {
      part.deleteSync();
      have = 0;
    }
    if (have == size) return;
    final ask = http.Request('GET', Uri.parse(url))..headers.addAll({..._headers, if (have > 0) 'Range': 'bytes=$have-'});
    final answer = await _client.send(ask).timeout(const Duration(seconds: 25));
    if (answer.statusCode == 404) throw const _Refused('Fichier introuvable');
    if (answer.statusCode != 200 && answer.statusCode != 206) throw HttpException('Réponse ${answer.statusCode}');
    if (answer.statusCode == 200) have = 0;
    final out = part.openSync(mode: have == 0 ? FileMode.writeOnly : FileMode.writeOnlyAppend);
    var shown = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      await for (final chunk in answer.stream.timeout(const Duration(seconds: 30))) {
        if (_closed) return;
        have += chunk.length;
        if (have > size) throw const _Refused('Fichier refusé');
        out.writeFromSync(chunk);
        final now = DateTime.now();
        if (now.difference(shown).inMilliseconds < 200) continue;
        shown = now;
        progress = have / size;
        notifyListeners();
      }
      out.flushSync();
    } finally {
      out.closeSync();
    }
    if (have < size) throw const HttpException('Coupure');
  }

  static Future<String> _hash(File f) => Isolate.run(() async => (await sha256.bind(f.openRead()).first).toString());

  /// Installe la version prête. Le fichier est relu juste avant : personne n'a
  /// pu le changer entre-temps.
  Future<void> apply({bool relaunch = true}) async {
    if (!ready) return;
    final file = _file;
    _set(UpdatePhase.installing);
    try {
      if (!file.existsSync() || await _hash(file) != release!.hash) {
        if (file.existsSync()) file.deleteSync();
        throw const _Refused('Fichier refusé');
      }
      await install(file, relaunch: relaunch);
      _set(UpdatePhase.ready);
    } on _Refused catch (e) {
      _set(UpdatePhase.failed, error: e.message);
    } on Object catch (e) {
      debugPrint('Installation : $e');
      _set(UpdatePhase.ready, error: 'Installation annulée');
    }
  }
}
