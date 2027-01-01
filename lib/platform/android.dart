/// Pont vers le code Android : choix de fichiers, partage, copie, mise à jour.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../import/importer.dart';

abstract final class AndroidBridge {
  static const _channel = MethodChannel('io.github.aarmad.fourmusic/android');
  static final _shared = StreamController<List<Incoming>>.broadcast();

  static List<Incoming> _files(Object? raw) => [
        for (final f in (raw as List?) ?? const [])
          if (f case {'name': final String name, 'uri': final String uri}) Incoming(name, uri: uri, folder: f['folder'] as String?, play: f['play'] != null),
      ];

  /// Bords transparents et icônes claires. Sans fenêtre, Android ne répond pas :
  /// il ne faut donc jamais attendre ces réglages.
  static void dress() {
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Color(0x00000000),
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0x00000000),
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }

  /// Écoute les morceaux envoyés à l'appli par « Partager » ou « Ouvrir avec ».
  static Future<Stream<List<Incoming>>> listen() async {
    if (!Platform.isAndroid) return const Stream.empty();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') _shared.add(_files(call.arguments));
      if (call.method == 'attached') await _attached();
    });
    final early = _files(await _try<List<Object?>>('takeShared'));
    if (early.isNotEmpty) scheduleMicrotask(() => _shared.add(early));
    return _shared.stream;
  }

  static bool _missed = false, _strict = false;
  static int? _sound;
  static Map<String, Object?>? _widget;

  /// Une voiture, une montre ou Android lui-même, au démarrage du téléphone,
  /// peut réveiller l'appli sans sa fenêtre : ce code n'est alors pas encore
  /// relié, et l'appel sera refait plus tard.
  static Future<T?> _try<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      _missed = true;
      return null;
    }
  }

  static Future<void> _attached() async {
    if (!_missed) return;
    _missed = false;
    if (_strict) await _try<void>('strictButtons');
    if (_sound != null) await _try<void>('sound', _sound);
    if (_widget != null) await _try<void>('widget', _widget);
    final files = _files(await _try<List<Object?>>('takeShared'));
    if (files.isNotEmpty) _shared.add(files);
  }

  /// Vrai quand un écran d'Android demandé par l'appli la couvre : choix de
  /// fichiers, égaliseur, ou accord pour une mise à jour.
  static bool waiting = false;

  static Future<List<Incoming>> _pick(String method, [Object? args]) async {
    waiting = true;
    try {
      return _files(await _channel.invokeMethod<List<Object?>>(method, args));
    } finally {
      waiting = false;
    }
  }

  static Future<List<Incoming>> pickFiles() => _pick('pickFiles');

  /// Un seul fichier du genre voulu, par exemple `image/*`.
  static Future<Incoming?> pickOne(String type) async => (await _pick('pickOne', {'type': type})).firstOrNull;

  static Future<List<Incoming>> pickFolder() => _pick('pickFolder');

  /// Copie un fichier choisi et rend son empreinte SHA-256.
  static Future<String> copy(String uri, String target) async {
    try {
      return (await _channel.invokeMethod<String>('copy', {'uri': uri, 'target': target}))!;
    } on PlatformException catch (e) {
      throw FileSystemException(e.message ?? 'Copie impossible', uri, OSError(e.message ?? '', switch (e.code) { 'full' => 28, 'denied' => 13, 'missing' => 2, _ => 5 }));
    }
  }

  static Future<void> open(String url) => _channel.invokeMethod('open', {'url': url});
  static Future<void> toBackground() => _channel.invokeMethod('toBackground');

  // --- Mise à jour ---

  /// Vrai si Android laisse l'appli se remplacer sans rien demander.
  static Future<bool> alone() async => await _channel.invokeMethod<bool>('alone') ?? false;

  /// Vrai sur une connexion payante au volume, comme la 4G.
  static Future<bool> metered() async => await _channel.invokeMethod<bool>('metered') ?? false;

  /// Annonce la piste audio aux égaliseurs du téléphone.
  static void sound(int id) {
    if (id != _sound) unawaited(_try<void>('sound', _sound = id));
  }

  /// Morceau montré par le widget de l'écran d'accueil.
  static void widget({String? title, String? artist, String? cover, required bool playing}) =>
      unawaited(_try<void>('widget', _widget = {'title': title, 'artist': artist, 'cover': cover, 'playing': playing}));

  /// Touches d'un casque : « Pause » ne lance jamais la musique, « Lecture » ne
  /// l'arrête jamais.
  static void strictButtons() {
    _strict = true;
    unawaited(_try<void>('strictButtons'));
  }

  /// Propose de poser le widget. Faux si l'écran d'accueil ne sait pas faire.
  static Future<bool> offerWidget() async => waiting = await _channel.invokeMethod<bool>('offerWidget') ?? false;

  /// Ouvre l'égaliseur du téléphone. Faux s'il n'en a pas.
  static Future<bool> equalizer() async => waiting = await _channel.invokeMethod<bool>('equalizer') ?? false;

  /// Installe un APK déjà vérifié : avec l'écran d'Android si [ask], qui propose
  /// ensuite de rouvrir l'appli, sinon sans rien montrer.
  static Future<void> install(String path, {required bool ask}) {
    waiting = ask;
    return _channel.invokeMethod('install', {'path': path, 'ask': ask});
  }
}
