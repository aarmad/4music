import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/core/paths.dart';
import 'package:fourmusic/data/database.dart';
import 'package:fourmusic/data/library.dart';
import 'package:fourmusic/data/prefs.dart';
import 'package:fourmusic/import/importer.dart';
import 'package:fourmusic/infos/web.dart';
import 'package:fourmusic/infos/worker.dart';
import 'package:path/path.dart' as p;

/// Essai à la demande avec les vrais services, sur les fichiers d'un dossier :
///
///     EN_LIGNE=<dossier> flutter test test/en_ligne_test.dart
void main() {
  final folder = Platform.environment['EN_LIGNE'];
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('vrais services', () async {
    final dir = Directory.systemTemp.createTempSync('fourmusic');
    final db = AppDatabase.memory();
    final paths = AppPaths(Directory(p.join(dir.path, 'appli')));
    final library = await Library.open(db, paths);
    final worker = Worker(library, Prefs(db), Web('1.0.0'));
    final clock = Stopwatch()..start();
    await Importer(library).add(await Importer.expand([folder!]));
    worker.start();
    var left = await library.pendingTasks();
    while (left.isNotEmpty && clock.elapsed < const Duration(seconds: 150)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      left = await library.pendingTasks();
    }
    stdout.writeln('RÉSULTAT en ${clock.elapsed.inSeconds} s, reste $left');
    for (final t in library.tracks) {
      final cover = t.cover == null ? 'aucune' : '${paths.coverFile(t.cover!).lengthSync() ~/ 1024} ko';
      final l = await library.lyricsOf(t.id);
      // Jamais le texte des paroles : seulement leur forme.
      stdout.writeln('RÉSULTAT ${t.originalName} => ${t.title} | ${t.artist} | ${t.album} | ${t.year} | ${t.genre} | piste ${t.trackNo} | '
          'pochette $cover | paroles ${t.lyrics.name} (${l.source}) ${l.lyrics.lines.length} lignes, calées ${l.lyrics.synced} | volume ${t.gain?.toStringAsFixed(1)} | à vérifier ${t.toCheck}');
      for (final task in await library.tasksOf(t.id)) {
        stdout.writeln('RÉSULTAT      ${task.kind.name} ${task.state.name} ${task.detail ?? ''}');
      }
    }
    worker.dispose();
    await pumpEventQueue();
    await db.close();
    dir.deleteSync(recursive: true);
  }, skip: folder == null ? 'À la demande, avec EN_LIGNE' : false, timeout: const Timeout(Duration(minutes: 4)));

  test('AcoustID comprend la demande et refuse une fausse clé', () async {
    final dir = Directory.systemTemp.createTempSync('fourmusic');
    final db = AppDatabase.memory();
    final prefs = Prefs(db);
    final library = await Library.open(db, AppPaths(Directory(p.join(dir.path, 'appli'))));
    await prefs.set('acoustid_appli', 'fausse');
    await prefs.set('acoustid_utilisateur', 'fausse');
    final sound = Directory(folder!).listSync().whereType<File>().firstWhere((f) => f.path.contains('introuvable'));
    await Importer(library).add(await Importer.expand([sound.path]));
    final worker = Worker(library, prefs, Web('1.0.0'))..start();
    for (var i = 0; i < 80 && prefs.text('acoustid_refus') == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    expect(prefs.text('acoustid_refus'), 'appli');
    worker.dispose();
    await pumpEventQueue();
    await db.close();
    dir.deleteSync(recursive: true);
  }, skip: folder == null ? 'À la demande, avec EN_LIGNE' : false, timeout: const Timeout(Duration(minutes: 1)));
}
