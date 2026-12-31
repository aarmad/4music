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
          if (f case {'name': final String name, 'uri': final String uri}) Incoming(name, uri: uri, folder: f['folder'] as String?),
      ];

  /// Écoute les morceaux envoyés à l'appli par « Partager » ou « Ouvrir avec ».
  static Future<Stream<List<Incoming>>> listen() async {
    if (!Platform.isAndroid) return const Stream.empty();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') _shared.add(_files(call.arguments));
    });
    final early = _files(await _channel.invokeMethod<List<Object?>>('takeShared'));
    if (early.isNotEmpty) scheduleMicrotask(() => _shared.add(early));
    return _shared.stream;
  }

  static Future<List<Incoming>> pickFiles() async => _files(await _channel.invokeMethod<List<Object?>>('pickFiles'));

  /// Un seul fichier du genre voulu, par exemple `image/*`.
  static Future<Incoming?> pickOne(String type) async => _files(await _channel.invokeMethod<List<Object?>>('pickOne', {'type': type})).firstOrNull;

  static Future<List<Incoming>> pickFolder() async => _files(await _channel.invokeMethod<List<Object?>>('pickFolder'));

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

  static Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;
  static Future<void> askInstall() => _channel.invokeMethod('askInstall');

  /// Vrai si Android laisse l'appli se remplacer sans rien demander.
  static Future<bool> alone() async => await _channel.invokeMethod<bool>('alone') ?? false;

  /// Vrai sur une connexion payante au volume, comme la 4G.
  static Future<bool> metered() async => await _channel.invokeMethod<bool>('metered') ?? false;

  /// Lance l'installation d'un APK déjà vérifié.
  static Future<void> install(String path) => _channel.invokeMethod('install', {'path': path});
}
