import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/core/paths.dart';
import 'package:fourmusic/data/database.dart';
import 'package:fourmusic/data/library.dart';
import 'package:fourmusic/data/prefs.dart';
import 'package:fourmusic/import/importer.dart';
import 'package:fourmusic/import/tags.dart';
import 'package:fourmusic/infos/analyse.dart';
import 'package:fourmusic/infos/finder.dart';
import 'package:fourmusic/infos/match.dart';
import 'package:fourmusic/infos/musicbrainz.dart';
import 'package:fourmusic/infos/web.dart';
import 'package:fourmusic/infos/worker.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

const minute3 = 180000;

Map<String, Object?> credit(String name) => {'name': name, 'joinphrase': ''};

Map<String, Object?> release(String id, String title, {String type = 'Album', List<String> others = const [], String status = 'Official', String date = '2019-04-12', String by = 'Nora Vell', int no = 3}) => {
      'id': id, 'title': title, 'status': status, 'date': date, 'artist-credit': [credit(by)], //
      'release-group': {'id': 'groupe-$id', 'title': title, 'primary-type': type, 'secondary-types': others},
      'media': [
        {'position': 1, 'track': [{'number': '$no', 'title': 'x'}], 'track-count': 12, 'track-offset': no - 1},
      ],
    };

Map<String, Object?> recordingJson(String id, String title, {String by = 'Nora Vell', int length = minute3, String note = '', List<Object?>? releases}) => {
      'id': id, 'title': title, 'length': length, 'disambiguation': note, 'artist-credit': [credit(by)], //
      'genres': [{'name': 'chanson', 'count': 4}, {'name': 'pop', 'count': 1}],
      'releases': releases ?? [release('a', 'Plume')],
    };

/// Faux services : chacun répond ce que l'essai a prévu, et tout est compté.
class Net {
  final List<http.Request> asked = [];
  Object? recordings = <Object?>[], groups = <Object?>[], heard, lyricsGet, lyricsSearch = <Object?>[];
  final Map<String, Object?> byId = {};
  final Map<String, List<int>> covers = {};
  bool down = false;
  int refuse = 0;

  late final client = MockClient((r) async {
    asked.add(r);
    if (down) throw const SocketException('coupé');
    if (refuse > 0) {
      refuse--;
      return http.Response('', 503, headers: {'retry-after': '1'});
    }
    http.Response json(Object? v, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(v)), status);
    final path = r.url.path;
    switch (r.url.host) {
      case 'musicbrainz.org':
        if (path == '/ws/2/recording') return json({'recordings': recordings});
        if (path == '/ws/2/release-group') return json({'release-groups': groups});
        final one = byId[path.split('/').last];
        return one == null ? json({'error': 'Not Found'}, 404) : json(one);
      case 'coverartarchive.org':
        final image = covers[path.split('/')[2]];
        return image == null ? http.Response('', 404) : http.Response.bytes(image, 200);
      case 'api.acoustid.org':
        return json(heard);
      case 'lrclib.net':
        return path == '/api/get' ? (lyricsGet == null ? json({'code': 404}, 404) : json(lyricsGet)) : json(lyricsSearch);
    }
    return http.Response('', 404);
  });

  int count(String host) => asked.where((r) => r.url.host == host).length;
}

void main() {
  late Directory dir;
  late AppDatabase db;
  late Library library;
  late Prefs prefs;
  late Net net;
  late Worker worker;
  Analysis? sound;
  final image = File('test/fixtures/pochette.png').readAsBytesSync();

  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  Worker make() => Worker(library, prefs, Web('1.0.0', client: net.client, pace: false), read: (path, {bool print = false, bool loudness = false}) async => sound);
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fourmusic');
    db = AppDatabase.memory();
    library = await Library.open(db, AppPaths(Directory(p.join(dir.path, 'appli'))));
    prefs = Prefs(db);
    net = Net();
    sound = const Analysis(duration: Duration(milliseconds: minute3), print: 'AQAB', loudness: -11);
    worker = make();
  });
  tearDown(() async {
    worker.dispose();
    await pumpEventQueue();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<Track> file(String name, {String? title, String? artist, String? album, String? lrc, int ms = minute3}) => library.add(NewTrack(
        id: shortHash(name).padRight(64, '0'),
        ext: 'mp3',
        size: 1000,
        name: name,
        tags: AudioTags('mp3')
          ..title = title
          ..artist = artist
          ..album = album
          ..duration = Duration(milliseconds: ms),
        lrc: lrc,
      ));

  /// Laisse le travail avancer jusqu'à ce que tout soit fini, ou en attente.
  Future<void> settle([bool Function()? until]) async {
    worker.start();
    for (var i = 0; i < 400; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      if (until != null ? until() : (await library.pendingTasks()).isEmpty && worker.current.isEmpty) return;
    }
    fail('Travail jamais fini : ${await library.pendingTasks()}');
  }

  Future<List<String?>> details(String id) async => [for (final t in await library.tasksOf(id)) '${t.kind.name}:${t.state.name}:${t.detail}'];

  group('ressemblances', () {
    test('les mentions annexes ne comptent pas, les vraies versions si', () {
      expect(plainTitle('Encre (Remastered 2011)'), 'Encre');
      expect(plainTitle('Encre - 2011 Remaster'), 'Encre');
      expect(plainTitle('Encre (feat. Duo Pastel) [Official Video]'), 'Encre');
      expect(plainTitle('Encre (Live à Lyon)'), 'Encre (Live à Lyon)');
      expect(plainTitle('Encre - Radio Edit'), 'Encre');
      expect(titleLikeness('Encre', 'ENCRE (Remastered)'), greaterThan(.95));
      expect(titleLikeness("L'été d'août", 'L’ete d’aout'), 1);
      expect(titleLikeness('Encre', 'Buvard'), lessThan(.5));
      expect(recordingKinds('Encre (Live)'), {'live'});
      expect(recordingKinds('Encre'), isEmpty);
    });
    test('le titre affiché perd « (album version) », rien de plus', () {
      expect(tidyTitle('Encre (album version)'), 'Encre');
      expect(tidyTitle('Encre [Explicit]'), 'Encre');
      expect(tidyTitle('Encre - Original Mix'), 'Encre');
      expect(tidyTitle('Encre (Live)'), 'Encre (Live)');
      expect(tidyTitle('Encre (Radio Edit)'), 'Encre (Radio Edit)');
      expect(tidyTitle('(Explicit)'), '(Explicit)');
    });
    test("le titre écrit sur l'album est préféré, s'il désigne le même morceau", () {
      Edition on(String track) => Edition.read({
            'id': 'a', 'title': 'Plume', //
            'media': [{'position': 1, 'track': [{'number': '3', 'title': track}]}],
          })!;
      const heard = Recording(id: 'r', title: 'Encre (album version)', artist: 'Nora Vell');
      expect(Found(heard, on('Encré'), sure: true).title, 'Encré');
      expect(Found(heard, on('インク'), sure: true).title, 'Encre');
      final again = Edition.read(on('Encré').toJson())!;
      expect((again.trackTitle, again.trackNo), ('Encré', 3));
    });
    test('artistes', () {
      expect(artistLikeness('Nora Vell feat. Duo Pastel', 'Nora Vell'), greaterThan(.9));
      expect(artistLikeness('Nora Vell & Duo Pastel', 'Nora Vell'), greaterThan(.9));
      expect(artistLikeness('The Tides', 'Tides'), 1);
      expect(artistLikeness('AC/DC', 'ACDC'), greaterThan(.9));
      expect(artistLikeness('Nora Vell', 'Petit Large'), lessThan(.6));
    });
    test("l'album d'origine passe avant les compilations", () {
      final r = Recording.read(recordingJson('r', 'Encre', releases: [
        release('best', 'Le meilleur', others: ['Compilation'], date: '2010-01-01'),
        release('single', 'Encre', type: 'Single', date: '2018-11-01', no: 1),
        release('re', 'Plume (Deluxe)', date: '2021-01-01'),
        release('a', 'Plume', date: '2019-04-12'),
        release('live', 'En concert', others: ['Live'], date: '2017-01-01'),
        release('faux', 'Plume', status: 'Bootleg', date: '2001-01-01'),
      ]))!;
      expect(r.sorted(null).first.id, 'a');
      expect(r.sorted('Le meilleur').first.id, 'best');
      expect(Recording.read(jsonDecode(jsonEncode(r)))!.sorted(null).first.trackNo, 3, reason: 'la version gardée suffit');
    });
  });

  group('infos', () {
    test('sans tags : le nom du fichier suffit à tout retrouver', () async {
      net.recordings = [recordingJson('r1', 'Encre (Live)', releases: [release('l', 'En concert', others: ['Live'])]), recordingJson('r2', 'Encre')];
      net.covers['groupe-a'] = image;
      final t = await file('Nora Vell - Encre.mp3');
      await settle();
      final now = library.track(t.id)!;
      expect([now.title, now.artist, now.album, now.year, now.trackNo, now.genre], ['Encre', 'Nora Vell', 'Plume', 2019, 3, 'Chanson']);
      expect(now.toCheck, isFalse);
      expect(library.paths.coverFile(now.cover!).readAsBytesSync(), image);
      expect(net.asked.every((r) => r.headers['User-Agent'] == '4music/1.0.0 ( https://github.com/aarmad/4music )'), isTrue);

      final before = net.asked.length;
      await library.schedule([t.id], {TaskKind.infos, TaskKind.cover});
      await settle();
      expect(net.asked.length, before, reason: 'réponses gardées, aucune nouvelle demande');
    });
    test('« Titre - Artiste » est compris aussi', () async {
      net.recordings = [recordingJson('r2', 'Encre')];
      final t = await file('Encre - Nora Vell.mp3');
      await settle();
      expect([library.track(t.id)!.title, library.track(t.id)!.artist], ['Encre', 'Nora Vell']);
    });
    test('inconnu : nom du fichier, et à vérifier', () async {
      final t = await file('Un truc introuvable.mp3');
      await settle();
      expect([library.track(t.id)!.title, library.track(t.id)!.artist, library.track(t.id)!.toCheck], ['Un truc introuvable', null, true]);
    });
    test("un autre artiste du même nom de titre n'est pas pris", () async {
      net.recordings = [recordingJson('r2', 'Encre', by: 'Petit Large')];
      final t = await file('Nora Vell - Encre.mp3');
      await settle();
      expect([library.track(t.id)!.artist, library.track(t.id)!.toCheck], ['Nora Vell', true]);
    });
    test('une correction survit à une nouvelle identification', () async {
      net.recordings = [recordingJson('r2', 'Encre')];
      final t = await file('Nora Vell - Encre.mp3');
      await settle();
      await library.edit([t.id], {Field.title: 'Mon encre', Field.album: 'Mon album'});
      await worker.search([t.id], kinds: {TaskKind.infos});
      await settle();
      expect([library.track(t.id)!.title, library.track(t.id)!.album, library.track(t.id)!.artist], ['Mon encre', 'Mon album', 'Nora Vell']);
    });
    test('les tags passent devant, seule la pochette est cherchée', () async {
      net.groups = [{'id': 'g', 'title': 'Plume', 'artist-credit': [credit('Nora Vell')]}];
      net.covers['g'] = image;
      final t = await file('x.mp3', title: 'Buvard', artist: 'Nora Vell', album: 'Plume');
      await settle();
      expect(library.track(t.id)!.cover, isNotNull);
      expect(net.asked.where((r) => r.url.path == '/ws/2/recording'), isEmpty);
      // Deuxième morceau du même album : l'image n'est pas retéléchargée.
      final n = net.asked.where((r) => r.url.host != 'lrclib.net').length;
      final u = await file('y.mp3', title: 'Encre', artist: 'Nora Vell', album: 'Plume');
      await settle();
      expect(library.track(u.id)!.cover, library.track(t.id)!.cover);
      expect(net.asked.where((r) => r.url.host != 'lrclib.net').length, n);
    });
    test('le son reconnaît un fichier au nom absurde', () async {
      await prefs.set('acoustid_appli', 'appli');
      await prefs.set('acoustid_utilisateur', 'moi');
      net.heard = {
        'status': 'ok',
        'results': [
          {'id': 'x', 'score': .97, 'recordings': [{'id': 'r9', 'title': 'Encre', 'duration': 180, 'sources': 40, 'artists': [credit('Nora Vell')]}, {'id': 'r8', 'title': 'Autre', 'duration': 180, 'sources': 1, 'artists': [credit('Quelqu\'un')]}]},
        ],
      };
      net.byId['r9'] = recordingJson('r9', 'Encre');
      final t = await file('audio_000123.mp3');
      await settle();
      final sent = net.asked.firstWhere((r) => r.url.host == 'api.acoustid.org');
      expect([sent.headers['Acoustid-App-Key'], sent.headers['Acoustid-User-Key'], sent.url.hasQuery], ['appli', 'moi', false], reason: 'les clés ne passent pas par une adresse');
      expect(utf8.decode(gzip.decode(sent.bodyBytes)), contains('duration=180'));
      expect([library.track(t.id)!.title, library.track(t.id)!.album, library.track(t.id)!.toCheck], ['Encre', 'Plume', false]);
    });
    test('clé refusée : signalée, et la recherche continue par le nom', () async {
      await prefs.set('acoustid_appli', 'appli');
      await prefs.set('acoustid_utilisateur', 'moi');
      net.heard = {'status': 'error', 'error': {'code': 6, 'message': 'invalid user API key'}};
      net.recordings = [recordingJson('r2', 'Encre')];
      final t = await file('Nora Vell - Encre.mp3');
      await settle();
      expect(prefs.text('acoustid_refus'), 'compte');
      expect(library.track(t.id)!.album, 'Plume');
    });
    test('réglage coupé : aucune demande', () async {
      await prefs.setFlag('chercher_infos', false);
      await prefs.setFlag('chercher_paroles', false);
      await file('Nora Vell - Encre.mp3');
      await settle(() => worker.current.isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(net.asked, isEmpty);
    });
  });

  group('réseau', () {
    test('coupure : rien de perdu, tout reprend', () async {
      net.down = true;
      net.recordings = [recordingJson('r2', 'Encre')];
      final t = await file('Nora Vell - Encre.mp3');
      await settle(() => worker.offline && worker.current.isEmpty);
      expect((await library.pendingTasks()).keys, containsAll([TaskKind.infos, TaskKind.cover, TaskKind.lyrics]));
      net.down = false;
      worker.wake();
      await settle();
      expect(library.track(t.id)!.album, 'Plume');
      expect(worker.offline, isFalse);
    });
    test('service débordé : on attend ce qu\'il demande', () async {
      net.refuse = 1;
      net.recordings = [recordingJson('r2', 'Encre')];
      final t = await file('Nora Vell - Encre.mp3');
      final watch = Stopwatch()..start();
      await settle();
      expect(watch.elapsedMilliseconds, greaterThan(950));
      expect(library.track(t.id)!.album, 'Plume');
    });
    test('les demandes à un service sont espacées', () async {
      final web = Web('1.0.0', client: net.client);
      final watch = Stopwatch()..start();
      await Future.wait([for (var i = 0; i < 3; i++) web.get(Uri.https('lrclib.net', '/api/search'))]);
      expect(watch.elapsedMilliseconds, greaterThan(1590));
    });
  });

  group('paroles', () {
    Map<String, Object?> hit({String title = 'Encre', String by = 'Nora Vell', double duration = 180, String? plain, String? synced, bool instrumental = false}) =>
        {'trackName': title, 'artistName': by, 'albumName': 'Plume', 'duration': duration, 'instrumental': instrumental, 'plainLyrics': plain, 'syncedLyrics': synced};
    const timed = '[00:01.00] Première\n[00:04.00] Deuxième';

    test('calées, trouvées du premier coup', () async {
      net.lyricsGet = hit(plain: 'Première\nDeuxième', synced: timed);
      final t = await file('a.mp3', title: 'Encre', artist: 'Nora Vell', album: 'Plume');
      await settle();
      expect(library.track(t.id)!.lyrics, LyricsState.synced);
      expect(net.count('lrclib.net'), 1);
    });
    test('texte simple remplacé par une version calée de même durée', () async {
      net.lyricsGet = hit(plain: 'Première\nDeuxième');
      net.lyricsSearch = [hit(synced: timed, duration: 201), hit(synced: timed, by: 'Un autre'), hit(synced: timed, duration: 181)];
      final t = await file('a.mp3', title: 'Encre', artist: 'Nora Vell', album: 'Plume');
      await settle();
      expect(library.track(t.id)!.lyrics, LyricsState.synced);
    });
    test('une version calée d\'une autre durée est refusée', () async {
      net.lyricsSearch = [hit(synced: timed, duration: 201)];
      final t = await file('a.mp3', title: 'Encre', artist: 'Nora Vell', album: 'Plume');
      await settle();
      expect(library.track(t.id)!.lyrics, LyricsState.none);
      expect(await details(t.id), contains('lyrics:done:rien'));
    });
    test('instrumental', () async {
      net.lyricsGet = hit(instrumental: true);
      final t = await file('a.mp3', title: 'Encre', artist: 'Nora Vell', album: 'Plume');
      await settle();
      expect(library.track(t.id)!.lyrics, LyricsState.instrumental);
    });
    test('un .lrc fourni n\'est jamais remplacé', () async {
      net.lyricsGet = hit(synced: timed);
      final t = await file('a.mp3', title: 'Encre', artist: 'Nora Vell', album: 'Plume', lrc: '[00:02.00]La mienne');
      await settle();
      expect(net.count('lrclib.net'), 0);
      expect((await library.lyricsOf(t.id)).lyrics.plainText, 'La mienne');
    });
    test('les paroles attendent que le morceau soit identifié', () async {
      net.recordings = [recordingJson('r2', 'Encre')];
      net.lyricsGet = hit(synced: timed);
      final t = await file('Nora Vell - Encre.mp3');
      await settle();
      final hosts = [for (final r in net.asked) r.url.host];
      expect(hosts.indexOf('musicbrainz.org'), lessThan(hosts.indexOf('lrclib.net')));
      expect(library.track(t.id)!.lyrics, LyricsState.synced);
    });
  });

  test('volume égal et durée exacte', () async {
    sound = const Analysis(duration: Duration(milliseconds: minute3 + 4000), loudness: -9);
    final t = await file('a.mp3', title: 'Encre', artist: 'Nora Vell', album: 'Plume');
    await settle();
    expect(library.track(t.id)!.gain, closeTo(-9, .01));
    expect(library.track(t.id)!.durationMs, minute3 + 4000);
  });
}
