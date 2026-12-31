/// Fenêtre de l'ordinateur : place gardée, fermeture, icône près de
/// l'horloge et fichiers ouverts depuis Windows.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../app/services.dart';
import '../data/library.dart';

abstract final class Desktop {
  static const _channel = MethodChannel('io.github.aarmad.fourmusic/window');
  static final StreamController<List<String>> _later = StreamController.broadcast();
  static List<String> _early = const [];
  static String _told = '';

  static final bool here = Platform.isWindows || Platform.isLinux;

  /// Vrai si l'appli a été posée par son installateur. Une version lancée
  /// depuis un autre dossier n'est jamais remplacée.
  static final bool installed = Platform.isWindows && File('${File(Platform.resolvedExecutable).parent.path}\\unins000.exe').existsSync();
  static Services? _app;

  /// Chemins des fichiers ouverts avec l'appli.
  static Stream<List<String>> get opened => Stream.multi((out) {
        if (_early.isNotEmpty) out.add(_early);
        _early = const [];
        final sub = _later.stream.listen(out.add);
        out.onCancel = sub.cancel;
      });

  static Future<void> attach(Services app, List<String> args) async {
    _early = [for (final a in args) if (!a.startsWith('-')) a];
    _app = app;
    if (!Platform.isWindows) return;
    _channel.setMethodCallHandler((call) => _called(app, call));
    await _channel.invokeMethod<void>('place', app.prefs.json('fenetre'));
    app.player.addListener(() => _tell(app));
    _tell(app);
  }

  /// Le titre de la fenêtre suit la musique.
  static void _tell(Services app) {
    final t = app.player.current, playing = app.player.playing;
    final title = t == null || !playing ? '4music' : '${t.title} · ${t.by}';
    if (_told == '$title|$playing') return;
    _told = '$title|$playing';
    unawaited(_channel.invokeMethod<void>('now', {'title': title, 'playing': playing}));
  }

  static Future<void> _called(Services app, MethodCall call) async {
    if (call.arguments case final Map<Object?, Object?> spot) {
      await app.prefs.set('fenetre', jsonEncode(spot.cast<String, Object?>()), quiet: true);
    }
    switch (call.method) {
      case 'opened':
        _later.add((call.arguments as List).cast<String>());
      case 'toggle':
        await app.player.toggle();
      case 'next':
        await app.player.next();
      // La musique ou une copie en cours continuent, fenêtre cachée.
      case 'close' when app.player.playing || app.importer.left > 0:
        await _channel.invokeMethod<void>('hide');
      case 'close' || 'leave':
        // Une mise à jour prête s'installe pendant que personne n'écoute.
        final ready = app.updater.ready && app.prefs.autoUpdate;
        await quit(app, before: ready ? () => app.updater.apply(relaunch: false) : null);
    }
  }

  /// Lance l'installateur, puis ferme l'appli pour lui laisser la place.
  static Future<void> update(File file, {required bool relaunch}) async {
    await Process.start(file.path, ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', if (relaunch) '/RELANCE'], mode: ProcessStartMode.detached);
    if (relaunch) await quit(_app!);
  }

  static Future<void> quit(Services app, {Future<void> Function()? before}) async {
    try {
      await before?.call().timeout(const Duration(seconds: 8));
    } on Object {
      // Ce sera pour la prochaine fois.
    }
    try {
      await app.close().timeout(const Duration(seconds: 3));
    } on Object {
      // On quitte quand même : la base sait se réparer.
    }
    Platform.isWindows ? await _channel.invokeMethod<void>('quit') : exit(0);
  }
}
