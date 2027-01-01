/// Tout ce que les écrans utilisent, réuni au démarrage.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/paths.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../data/prefs.dart';
import '../import/importer.dart';
import '../infos/web.dart';
import '../infos/worker.dart';
import '../platform/android.dart';
import '../platform/desktop.dart';
import '../player/engine.dart';
import '../player/fade_engine.dart';
import '../player/media_session.dart';
import '../player/player.dart';
import '../update/updater.dart';

class Services {
  Services._(this.paths, this.db, this.library, this.prefs, this.player, this.importer, this.updater, this.worker);

  final AppPaths paths;
  final AppDatabase db;
  final Library library;
  final Prefs prefs;
  final Player player;
  final Importer importer;
  final Updater updater;
  final Worker worker;

  /// « 1.0.0 ».
  String get version => updater.version;

  /// [base], [engine] et [session] ne sont donnés que par les essais.
  static Future<Services> open({AppPaths? paths, AppDatabase? base, AudioEngine? engine, bool session = true}) async {
    final where = paths ?? await AppPaths.open();
    where.clearTemp();
    final db = base ?? AppDatabase.file(where.database);
    final library = await Library.open(db, where);
    final prefs = Prefs(db);
    await prefs.load();
    final player = Player(library, prefs, engine ?? FadeEngine(() => JustAudioEngine(onSound: AndroidBridge.sound), () => Duration(seconds: prefs.fade)));
    final importer = Importer(library, copyUri: AndroidBridge.copy);
    var version = '1.0.0', build = 1;
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.version;
      build = int.tryParse(info.buildNumber) ?? 1;
    } on Object {
      // Sans importance hors d'une vraie appli installée.
    }
    final updater = Updater(
      paths: where,
      prefs: prefs,
      version: version,
      build: build,
      system: Platform.isAndroid ? 'android' : (Desktop.installed ? 'windows' : 'autre'),
      install: Platform.isAndroid ? (file, {required relaunch}) => AndroidBridge.install(file.path, ask: relaunch) : Desktop.update,
      metered: Platform.isAndroid ? AndroidBridge.metered : null,
    );
    final worker = Worker(library, prefs, Web(version));
    final all = Services._(where, db, library, prefs, player, importer, updater, worker);
    await player.restore();
    if (session) {
      try {
        await MediaSession.start(player);
      } on Object catch (e) {
        debugPrint('Commandes du système indisponibles : $e');
      }
    }
    unawaited(library.cleanTrash());
    return all;
  }

  Future<void> close() async {
    updater.dispose();
    worker.dispose();
    await player.dispose();
    await db.close();
  }
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final Services services;

  @override
  bool updateShouldNotify(AppScope old) => old.services != services;
}

extension ServicesOf on BuildContext {
  Services get app => getInheritedWidgetOfExactType<AppScope>()!.services;
  Library get library => app.library;
  Player get player => app.player;
  Prefs get prefs => app.prefs;
}
