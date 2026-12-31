/// Base locale de l'appli. Elle contient tout ce qu'il faut pour afficher la
/// bibliothèque, et garde chaque valeur avec sa provenance et sa date, pour que
/// la synchro puisse un jour fusionner deux appareils sans rien perdre.
library;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

part 'database.g.dart';

/// Où en sont les paroles d'un morceau. L'ordre est enregistré : on n'ajoute
/// qu'à la fin.
enum LyricsState { none, plain, synced, draft, instrumental }

/// Étapes automatiques après un ajout. Même règle : on n'ajoute qu'à la fin.
enum TaskKind { infos, cover, lyrics, loudness }

enum TaskState { pending, running, done, waiting, failed }

/// Un morceau : son fichier, et les valeurs retenues pour l'affichage.
@DataClassName('Track')
@TableIndex(name: 'tracks_added', columns: {#addedAt})
class Tracks extends Table {
  /// Empreinte SHA-256 du fichier : le même fichier ne donne qu'un morceau.
  TextColumn get id => text()();
  TextColumn get ext => text()();
  IntColumn get size => integer()();
  TextColumn get originalName => text()();
  IntColumn get addedAt => integer()();
  TextColumn get addedBy => text()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  IntColumn get bitrate => integer().nullable()();
  IntColumn get sampleRate => integer().nullable()();

  /// Correction de volume, en décibels, pour que les morceaux se suivent bien.
  RealColumn get gain => real().nullable()();

  TextColumn get title => text()();
  TextColumn get artist => text().nullable()();
  TextColumn get album => text().nullable()();
  TextColumn get albumArtist => text().nullable()();
  TextColumn get genre => text().nullable()();
  IntColumn get year => integer().nullable()();
  IntColumn get trackNo => integer().nullable()();
  IntColumn get discNo => integer().nullable()();

  /// Fichier de pochette : `<empreinte>.<extension>`.
  TextColumn get cover => text().nullable()();
  IntColumn get offsetMs => integer().withDefault(const Constant(0))();
  BoolColumn get toCheck => boolean().withDefault(const Constant(false))();
  IntColumn get lyrics => intEnum<LyricsState>().withDefault(const Constant(0))();
  IntColumn get favoriteAt => integer().nullable()();
  IntColumn get lastPlayedAt => integer().nullable()();
  IntColumn get plays => integer().withDefault(const Constant(0))();
  IntColumn get deletedAt => integer().nullable()();

  /// Titre, artiste et album sous leur forme de recherche.
  TextColumn get search => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Toutes les valeurs connues d'un champ, une par provenance.
class Facts extends Table {
  TextColumn get trackId => text()();
  TextColumn get field => text()();
  TextColumn get source => text()();
  TextColumn get value => text().nullable()();
  TextColumn get stamp => text()();

  @override
  Set<Column> get primaryKey => {trackId, field, source};
}

/// Textes de paroles, un par provenance.
@DataClassName('LyricText')
class LyricTexts extends Table {
  TextColumn get trackId => text()();
  TextColumn get source => text()();
  BoolColumn get synced => boolean()();
  TextColumn get body => text()();

  /// Paroles sous leur forme de recherche.
  TextColumn get search => text().withDefault(const Constant(''))();
  TextColumn get stamp => text()();

  @override
  Set<Column> get primaryKey => {trackId, source};
}

@DataClassName('Playlist')
class Playlists extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get createdAt => integer()();
  IntColumn get changedAt => integer()();
  TextColumn get stamp => text()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PlaylistEntry')
@TableIndex(name: 'entries_playlist', columns: {#playlistId, #rank})
class PlaylistEntries extends Table {
  TextColumn get id => text()();
  TextColumn get playlistId => text()();
  TextColumn get trackId => text()();

  /// Place dans la liste : un texte qu'on peut toujours intercaler.
  TextColumn get rank => text()();
  IntColumn get addedAt => integer()();
  TextColumn get stamp => text()();
  BoolColumn get removed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Historique d'écoute.
@DataClassName('Play')
@TableIndex(name: 'plays_at', columns: {#at})
@TableIndex(name: 'plays_track', columns: {#trackId})
class Plays extends Table {
  TextColumn get id => text()();
  TextColumn get trackId => text()();
  IntColumn get at => integer()();
  IntColumn get listenedMs => integer()();
  TextColumn get device => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Travail automatique restant pour chaque morceau.
@DataClassName('TrackTask')
class TrackTasks extends Table {
  TextColumn get trackId => text()();
  IntColumn get kind => intEnum<TaskKind>()();
  IntColumn get state => intEnum<TaskState>()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  IntColumn get notBefore => integer().withDefault(const Constant(0))();
  TextColumn get detail => text().nullable()();

  @override
  Set<Column> get primaryKey => {trackId, kind};
}

/// Réponses des services, y compris « rien trouvé », pour ne jamais
/// redemander la même chose.
@DataClassName('WebAnswer')
class WebAnswers extends Table {
  TextColumn get key => text()();
  IntColumn get status => integer()();
  TextColumn get body => text()();
  IntColumn get at => integer()();

  @override
  Set<Column> get primaryKey => {key};
}

@DataClassName('Setting')
class Settings extends Table {
  TextColumn get name => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {name};
}

/// La base a été écrite par une version plus récente de l'appli.
class NewerLibraryException implements Exception {
  const NewerLibraryException(this.found, this.known);

  final int found, known;

  @override
  String toString() => 'Bibliothèque en version $found, cette appli connaît la version $known';
}

@DriftDatabase(tables: [
  Tracks,
  Facts,
  LyricTexts,
  Playlists,
  PlaylistEntries,
  Plays,
  TrackTasks,
  WebAnswers,
  Settings,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  AppDatabase.file(File file)
      : super(NativeDatabase.createInBackground(file, setup: (db) {
          db.execute('PRAGMA journal_mode = WAL');
          db.execute('PRAGMA synchronous = NORMAL');
          db.execute('PRAGMA busy_timeout = 5000');
        }));

  AppDatabase.memory() : super(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from > to) throw NewerLibraryException(from, to);
        },
      );
}
