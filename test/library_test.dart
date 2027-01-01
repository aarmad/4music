import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/core/paths.dart';
import 'package:fourmusic/data/database.dart';
import 'package:fourmusic/data/library.dart';
import 'package:fourmusic/import/importer.dart';
import 'package:fourmusic/import/tags.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late AppDatabase db;
  late Library library;
  var now = DateTime(2026, 12, 31, 12).millisecondsSinceEpoch;

  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fourmusic');
    db = AppDatabase.memory();
    library = await Library.open(db, AppPaths(Directory(p.join(dir.path, 'appli'))), now: () => now += 1000);
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  /// Morceau inventé, sans fichier.
  Future<Track> track(String title, {String? artist, String? album, String? albumArtist, int? no, int? disc, String? lrc, String? name}) {
    final id = shortHash('$title|$artist|$album').padRight(64, '0');
    final tags = AudioTags('mp3')
      ..title = title
      ..artist = artist
      ..album = album
      ..albumArtist = albumArtist
      ..trackNo = no
      ..discNo = disc
      ..duration = const Duration(minutes: 3);
    return library.add(NewTrack(id: id, ext: 'mp3', size: 1000, name: name ?? '$title.mp3', tags: tags, lrc: lrc));
  }

  Directory source() => Directory(p.join(dir.path, 'source'))..createSync();
  File fixture(String name, [String? as]) =>
      File('test/fixtures/$name').copySync(p.join(source().path, as ?? name));

  /// Une bibliothèque relue depuis la même base doit être identique.
  Future<Library> reopened() => Library.open(db, library.paths, now: () => now += 1000);

  group('ajout', () {
    test('MP3, FLAC et .lrc : tout est rangé, l\'original est intact', () async {
      final mp3 = fixture('v23.mp3', 'Marée basse.mp3');
      final before = mp3.readAsBytesSync();
      File(p.join(source().path, 'Marée basse.lrc')).writeAsStringSync('[00:00.50]Première ligne\n[00:01.00]Deuxième');
      final flac = fixture('nu.flac', 'Nora - Carbone.flac');
      final importer = Importer(library);
      final done = await importer.add([Incoming.file(mp3.path), Incoming.file(flac.path)]);
      expect(done.map((i) => i.state), everyElement(ItemState.added));
      expect(importer.busy, isFalse);

      final a = library.track(done.first.trackId!)!, b = library.track(done.last.trackId!)!;
      expect((a.title, a.artist, a.album, a.trackNo), ('Marée basse', 'Petit Large', 'Rivages', 3));
      expect(a.lyrics, LyricsState.synced);
      expect((await library.lyricsOf(a.id)).source, LyricSource.file);
      expect(library.cover(a.cover)!.existsSync(), isTrue);
      expect(library.audioFile(a).readAsBytesSync(), before);
      expect((b.title, b.artist, b.ext), ('Carbone', 'Nora', 'flac'));
      expect(b.lyrics, LyricsState.none);

      expect(mp3.readAsBytesSync(), before);
      expect(library.paths.temp.listSync(), isEmpty);

      final again = await reopened();
      expect(again.tracks, library.tracks);
      expect(again.device, library.device);
    });

    test('un doublon n\'est pas ajouté deux fois, même sous un autre nom', () async {
      final importer = Importer(library);
      await importer.add([Incoming.file(fixture('v23.mp3').path)]);
      final again = await importer.add([Incoming.file(fixture('v23.mp3', 'copie.mp3').path)]);
      expect(again.single.state, ItemState.known);
      expect(library.tracks.length, 1);
    });

    test('un morceau à la corbeille revient quand on le rajoute', () async {
      final importer = Importer(library);
      final id = (await importer.add([Incoming.file(fixture('v23.mp3').path)])).single.trackId!;
      await library.discard([id]);
      expect(library.tracks, isEmpty);
      expect(library.trash.single.id, id);
      final back = await importer.add([Incoming.file(fixture('v23.mp3', 'b.mp3').path)]);
      expect(back.single.state, ItemState.restored);
      expect(library.tracks.single.id, id);

      await library.discard([id]);
      await library.purge([id]);
      expect(library.trash, isEmpty);
      expect(library.paths.audio.listSync(recursive: true).whereType<File>(), isEmpty);
      expect(library.paths.covers.listSync(), isEmpty);
      final third = await importer.add([Incoming.file(fixture('v23.mp3', 'c.mp3').path)]);
      expect(third.single.state, ItemState.added);
      expect(library.tracks.single.title, 'Marée basse');
    });

    test('paroles ajoutées seules, après coup', () async {
      final importer = Importer(library);
      await importer.add([Incoming.file(fixture('v23.mp3', '03 mer.mp3').path)]);
      File lrc(String name, String text) => File(p.join(source().path, name))..writeAsStringSync(text);
      final byName = await importer.add([Incoming.file(lrc('03 MER.lrc', '[00:01.00]Un').path)]);
      expect(byName.single.state, ItemState.attached);
      final byTags = await importer.add([Incoming.file(lrc('x.lrc', '[ti:Marée Basse]\n[ar:Petit Large]\n[00:01.00]Deux').path)]);
      expect(byTags.single.state, ItemState.attached);
      expect((await library.lyricsOf(library.tracks.single.id)).lyrics.plainText, 'Deux');
      final byGuess = await importer.add([Incoming.file(lrc('Petit Large - Marée basse.lrc', '[00:01.00]Trois').path)]);
      expect(byGuess.single.state, ItemState.attached);
      final lost = await importer.add([Incoming.file(lrc('Inconnu.lrc', '[00:01.00]Quatre').path)]);
      expect((lost.single.state, lost.single.message), (ItemState.failed, 'Aucun morceau à ce nom'));
    });

    test('un mauvais fichier n\'arrête pas les autres', () async {
      final fake = File(p.join(source().path, 'liste.mp3'))..writeAsStringSync('des courses');
      final done = await Importer(library).add([
        Incoming.file(fake.path),
        Incoming.file(p.join(source().path, 'absent.mp3')),
        Incoming.file(fixture('v24.mp3').path),
      ]);
      expect(done.map((i) => i.state), [ItemState.failed, ItemState.failed, ItemState.added]);
      expect((done[0].message, done[1].message), ('Ni MP3 ni FLAC', 'Fichier introuvable'));
      expect(library.paths.temp.listSync(), isEmpty);
    });

    test('une playlist d\'un autre lecteur est refaite', () async {
      fixture('v23.mp3').renameSync(p.join(source().path, 'un.mp3'));
      fixture('v24.mp3').renameSync(p.join(source().path, 'deux.mp3'));
      final list = File(p.join(source().path, 'Été.m3u8'))..writeAsStringSync('\ufeff#EXTM3U\r\n#EXTINF:12,X\r\n.\\deux.mp3\r\n\r\nun.mp3\r\nparti.mp3\r\nhttp://radio.test/a.mp3\r\n');
      // Choisie seule, elle amène ses morceaux.
      final found = await Importer.expand([list.path]);
      expect(found.map((f) => f.name), ['deux.mp3', 'un.mp3', 'Été.m3u8']);
      final importer = Importer(library);
      final done = await importer.add(found.reversed.toList());
      expect((done.last.playlist, done.last.message), ('Été', 'Playlist · 2 titres sur 4'));
      String order() => library.playlists.single.tracks.map((t) => t.originalName).join(' ');
      expect(order(), 'deux.mp3 un.mp3');
      // Une seconde fois, depuis un autre dossier : par le nom, sans doublon.
      final again = await Importer(library).add([Incoming.file((File(p.join(source().path, 'b', 'été.m3u'))..createSync(recursive: true)..writeAsStringSync('#PLAYLIST:été\n/Musique/un.mp3\n')).path)]);
      expect(again.single.state, ItemState.attached);
      expect(order(), 'deux.mp3 un.mp3');
    });

    test('un dossier est parcouru, le reste est ignoré', () async {
      final deep = Directory(p.join(source().path, 'Album', 'Disque 1'))..createSync(recursive: true);
      fixture('v23.mp3').renameSync(p.join(deep.path, '1.mp3'));
      File(p.join(deep.path, '1.lrc')).writeAsStringSync('[00:01.00]Un');
      File(p.join(deep.path, 'pochette.jpg')).writeAsStringSync('x');
      final found = await Importer.expand([source().path]);
      expect(found.map((f) => f.name), ['1.lrc', '1.mp3']);
      final done = await Importer(library).add(found);
      expect(done.single.state, ItemState.added);
      expect(library.tracks.single.lyrics, LyricsState.synced);
    });
  });

  group('infos', () {
    test('ordre : correction, tags, Internet, nom du fichier', () async {
      final t = await track('Track 01', name: 'Nora - Carbone.mp3');
      expect((t.title, t.artist), ('Carbone', 'Nora'));
      await library.setFacts([t.id], Source.web, {Field.title: 'Carbone (single)', Field.artist: 'Nora V.', Field.doubt: '1'});
      expect((library.track(t.id)!.title, library.track(t.id)!.toCheck), ('Carbone (single)', true));
      await library.edit([t.id], {Field.title: 'Mon titre', Field.artist: ''});
      var now = library.track(t.id)!;
      expect((now.title, now.artist, now.toCheck), ('Mon titre', null, false));
      await library.edit([t.id], {Field.title: null, Field.artist: null});
      now = library.track(t.id)!;
      expect((now.title, now.artist), ('Carbone (single)', 'Nora V.'));
      // Une nouvelle réponse d'Internet ne touche pas une correction.
      await library.edit([t.id], {Field.title: 'Mon titre'});
      await library.setFacts([t.id], Source.web, {Field.title: 'Autre'});
      expect(library.track(t.id)!.title, 'Mon titre');
      expect((await reopened()).track(t.id)!.title, 'Mon titre');
    });

    test('travail à faire : les infos avant le reste', () async {
      const all = {TaskKind.infos, TaskKind.cover, TaskKind.lyrics};
      final t = await track('Track 01', name: 'Nora - Carbone.mp3');
      expect(await library.pendingTasks(), {TaskKind.infos: 1, TaskKind.cover: 1, TaskKind.lyrics: 1, TaskKind.loudness: 1});
      final first = (await library.nextTask(all))!;
      expect((first.trackId, first.kind), (t.id, TaskKind.infos));
      // Sans réseau, les infos attendent, et les paroles aussi.
      await library.finishTask(first, TaskState.pending, retry: const Duration(minutes: 5));
      expect(await library.nextTask(all), isNull);
      expect((await library.nextTask({TaskKind.lyrics}))!.kind, TaskKind.lyrics);
      now += const Duration(minutes: 6).inMilliseconds;
      final second = (await library.nextTask(all))!;
      expect((second.kind, second.attempts), (TaskKind.infos, 1));
      await library.finishTask(second, TaskState.done);
      expect((await library.nextTask(all))!.kind, TaskKind.cover);
    });

    test('décalage des paroles', () async {
      final t = await track('Un', artist: 'Nora');
      await library.edit([t.id], {Field.offset: '-250'});
      expect(library.track(t.id)!.offsetMs, -250);
    });
  });

  group('paroles', () {
    test('la meilleure source gagne, rien n\'est perdu', () async {
      final t = await track('Un', artist: 'Nora');
      Future<String?> source() async => (await library.lyricsOf(t.id)).source;
      await library.setLyrics(t.id, LyricSource.whisper, '[00:01.00]transcrit');
      expect(library.track(t.id)!.lyrics, LyricsState.draft);
      await library.setLyrics(t.id, LyricSource.lrclib, 'texte simple');
      expect((await source(), library.track(t.id)!.lyrics), (LyricSource.lrclib, LyricsState.plain));
      await library.setLyrics(t.id, LyricSource.file, 'texte fourni sans instants');
      expect(await source(), LyricSource.file);
      await library.setLyrics(t.id, LyricSource.aligned, '[00:01.00]calé');
      expect(await source(), LyricSource.aligned);
      await library.setLyrics(t.id, LyricSource.lrclib, '[00:01.00]calé sur Internet');
      expect(await source(), LyricSource.lrclib);
      await library.setLyrics(t.id, LyricSource.file, '[00:01.00]calé par moi');
      expect(await source(), LyricSource.file);
      await library.setLyrics(t.id, LyricSource.user, '[00:01.00]corrigé');
      expect(await source(), LyricSource.user);
      await library.removeLyrics(t.id, LyricSource.user);
      expect(await source(), LyricSource.file);
    });

    test('instrumental', () async {
      final t = await track('Un', artist: 'Nora');
      await library.setFacts([t.id], Source.web, {Field.instrumental: '1'});
      expect(library.track(t.id)!.lyrics, LyricsState.instrumental);
      await library.setLyrics(t.id, LyricSource.lrclib, 'finalement si');
      expect(library.track(t.id)!.lyrics, LyricsState.plain);
    });

    test('recherche dans les paroles, même à cheval sur deux lignes', () async {
      final t = await track('Un', artist: 'Nora', lrc: '[00:01.00]La mer s\'est retirée\n[00:04.00]sans faire de bruit');
      await track('Deux', artist: 'Nora');
      expect((await library.searchLyrics('MER s est')).single.line, 'La mer s\'est retirée');
      expect((await library.searchLyrics('retiree sans')).single.track.id, t.id);
      expect(await library.searchLyrics('montagne'), isEmpty);
      await library.discard([t.id]);
      expect(await library.searchLyrics('la mer'), isEmpty);
    });
  });

  group('classement', () {
    test('albums : disques, compilations et albums du même nom', () async {
      await track('B', artist: 'Nora', album: 'Rivages', no: 2, disc: 1);
      await track('A', artist: 'Nora feat. Duo', album: 'rivages', no: 1, disc: 1);
      await track('C', artist: 'Nora', album: 'Rivages', no: 1, disc: 2);
      await track('X', artist: 'Zed', album: 'Best of', no: 1);
      await track('Y', artist: 'Yan', album: 'Best of', no: 1);
      for (final (i, a) in ['Ana', 'Bob', 'Cléo'].indexed) {
        await track('Été $i', artist: a, album: 'Été 2019', no: i + 1);
      }
      final albums = library.albums;
      expect(albums.map((a) => '${a.title}/${a.artist}').toSet(), {'Rivages/Nora', 'Best of/Zed', 'Best of/Yan', 'Été 2019/Divers artistes'});
      final rivages = albums.firstWhere((a) => a.artist == 'Nora');
      expect(rivages.tracks.map((t) => t.title), ['A', 'B', 'C']);
      expect(library.albumOf(rivages.tracks.first), same(rivages));
      expect(library.artist('nora')!.tracks.length, 3);
      expect(library.artist('Duo')!.tracks.single.title, 'A');
    });

    test('recherche : le titre exact d\'abord, sans accents', () async {
      await track('La mer', artist: 'Nora');
      await track('Mer', artist: 'Zed');
      await track('Autre', artist: 'Mer du Nord');
      await track('Rien', artist: 'Yan', album: 'Mère');
      expect(library.search('mer').map((t) => t.title), ['Mer', 'La mer', 'Autre', 'Rien']);
      expect(library.search('nora mer').single.title, 'La mer');
      expect(library.search('mere').single.title, 'Rien');
      expect(library.search('  '), isEmpty);
    });

    test('tris', () async {
      await track('Les îles', artist: 'Zed', no: 2, album: 'B');
      await track('Demain', artist: 'Ana', no: 1, album: 'B');
      await track('Zone', artist: 'Ana', no: 1, album: 'A');
      List<String> by(TrackSort s, {bool r = false}) => library.sorted(library.tracks, s, reversed: r).map((t) => t.title).toList();
      expect(by(TrackSort.title), ['Demain', 'Les îles', 'Zone']);
      expect(by(TrackSort.title, r: true), ['Zone', 'Les îles', 'Demain']);
      expect(by(TrackSort.artist), ['Zone', 'Demain', 'Les îles']);
      expect(by(TrackSort.added), ['Zone', 'Demain', 'Les îles']);
    });

    test('favoris et historique', () async {
      final a = await track('A', artist: 'N'), b = await track('B', artist: 'N');
      await library.favorite([a.id], true);
      await library.favorite([b.id], true);
      expect(library.favorites.map((t) => t.title), ['B', 'A']);
      await library.favorite([b.id], false);
      expect(library.favorites.single.title, 'A');
      await library.addPlay(b.id, 5000, const Duration(seconds: 100));
      await library.addPlay(a.id, 6000, const Duration(seconds: 100));
      await library.addPlay(a.id, 7000, const Duration(seconds: 100));
      expect(library.mostPlayed.map((t) => (t.title, t.plays)), [('A', 2), ('B', 1)]);
      expect((await library.history()).map((h) => h.at), [7000, 6000, 5000]);
      expect((await library.playsBetween(5500, 7000)).length, 1);
      await library.clearHistory();
      expect(library.recent, isEmpty);
    });

    test('corbeille : vidée après trente jours seulement', () async {
      final a = await track('A', artist: 'N'), b = await track('B', artist: 'N');
      await library.discard([a.id]);
      now += const Duration(days: 20).inMilliseconds;
      await library.discard([b.id]);
      await library.cleanTrash();
      expect(library.trash.length, 2);
      now += const Duration(days: 11).inMilliseconds;
      await library.cleanTrash();
      expect(library.trash.single.title, 'B');
      await library.restore([b.id]);
      expect(library.tracks.single.title, 'B');
    });
  });

  group('playlists', () {
    late String id;
    late List<Track> four;
    setUp(() async {
      four = [for (final t in ['A', 'B', 'C', 'D']) await track(t, artist: 'N')];
      id = await library.createPlaylist('Route', [for (final t in four) t.id]);
    });
    List<String> titles(Library l) => l.playlist(id)!.tracks.map((t) => t.title).toList();

    test('ajouter sans doublon, retirer, annuler', () async {
      expect(await library.addToPlaylist(id, [four[0].id]), 0);
      expect(await library.addToPlaylist(id, [four[0].id], again: true), 1);
      expect(titles(library), ['A', 'B', 'C', 'D', 'A']);
      final gone = library.playlist(id)!.entries.sublist(1, 3);
      await library.removeFromPlaylist(id, gone.map((e) => e.id));
      expect(titles(library), ['A', 'D', 'A']);
      await library.restoreEntries(id, gone);
      expect(titles(library), ['A', 'B', 'C', 'D', 'A']);
      expect(titles(await reopened()), ['A', 'B', 'C', 'D', 'A']);
    });

    test('déplacer, même avec un morceau à la corbeille', () async {
      await library.moveInPlaylist(id, 0, 2);
      expect(titles(library), ['B', 'C', 'A', 'D']);
      await library.discard([four[1].id]);
      expect(titles(library), ['C', 'A', 'D']);
      await library.moveInPlaylist(id, 2, 0);
      expect(titles(library), ['D', 'C', 'A']);
      await library.restore([four[1].id]);
      expect(titles(library), ['D', 'B', 'C', 'A']);
      expect(titles(await reopened()), ['D', 'B', 'C', 'A']);
      for (var i = 0; i < 60; i++) {
        await library.moveInPlaylist(id, 3, 0);
      }
      expect(titles(library), ['D', 'B', 'C', 'A']);
    });

    test('renommer, supprimer, annuler', () async {
      await library.renamePlaylist(id, 'Trajet');
      expect(library.playlists.single.name, 'Trajet');
      await library.removePlaylist(id);
      expect(library.playlists, isEmpty);
      await library.restorePlaylist(id);
      expect(titles(library).length, 4);
      await library.discard([four[0].id]);
      await library.purge([four[0].id]);
      expect(titles(library), ['B', 'C', 'D']);
    });
  });

  test('une base écrite par une version plus récente n\'est pas ouverte', () async {
    final file = File(p.join(dir.path, 'neuve.db'));
    final first = AppDatabase.file(file);
    await first.customStatement('PRAGMA user_version = 99');
    await first.close();
    final second = AppDatabase.file(file);
    await expectLater(second.select(second.settings).get(), throwsA(anything));
    await second.close();
  });
}
