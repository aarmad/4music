import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/core/paths.dart';
import 'package:fourmusic/data/database.dart';
import 'package:fourmusic/data/library.dart';
import 'package:fourmusic/data/mixes.dart';
import 'package:fourmusic/data/prefs.dart';
import 'package:fourmusic/import/importer.dart';
import 'package:fourmusic/import/tags.dart';
import 'package:fourmusic/player/engine.dart';
import 'package:fourmusic/player/play_queue.dart';
import 'package:fourmusic/player/player.dart';

/// Moteur muet, piloté par les tests.
class FakeEngine implements AudioEngine {
  final _playing = StreamController<bool>.broadcast(sync: true);
  final _states = StreamController<EngineState>.broadcast(sync: true);
  final _advanced = StreamController<int>.broadcast(sync: true);
  final _positions = StreamController<Duration>.broadcast(sync: true);
  final _errors = StreamController<String>.broadcast(sync: true);

  Sound? now, next;
  double volume = 1;
  int opened = 0;
  @override
  bool playing = false;
  @override
  EngineState state = EngineState.idle;
  @override
  Duration position = Duration.zero;
  @override
  Duration? duration;
  @override
  Stream<int> get advanced => _advanced.stream;
  @override
  Stream<String> get errors => _errors.stream;
  @override
  Stream<bool> get playingChanges => _playing.stream;
  @override
  Stream<Duration> get positions => _positions.stream;
  @override
  Stream<EngineState> get states => _states.stream;

  void _set(EngineState s) {
    state = s;
    _states.add(s);
  }

  @override
  Future<void> open(Sound now, Sound? next, {Duration at = Duration.zero, required bool play}) async {
    opened++;
    this.now = now;
    this.next = next;
    position = at;
    _set(EngineState.ready);
    if (play) await this.play();
  }

  @override
  Future<void> setNext(Sound? next) async => this.next = next;
  @override
  Future<void> play() async => _playing.add(playing = true);
  @override
  Future<void> pause() async => _playing.add(playing = false);
  @override
  Future<void> seek(Duration to) async {
    position = to;
    if (state == EngineState.ended) _set(EngineState.ready);
  }

  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> stop() async {
    playing = false;
    now = next = null;
    _set(EngineState.idle);
  }

  @override
  Future<void> dispose() async {}

  /// Fait avancer la lecture de [d], seconde par seconde.
  void run(Duration d) {
    for (var i = 0; i < d.inSeconds; i++) {
      _positions.add(position += const Duration(seconds: 1));
    }
  }

  /// Fin du morceau en cours : enchaîne, ou s'arrête s'il n'y a rien après.
  void finish() {
    if (next == null) {
      _set(EngineState.ended);
      return;
    }
    now = next;
    next = null;
    position = Duration.zero;
    _advanced.add(now!.key);
  }

  void fail() => _errors.add('illisible');
}

void main() {
  late Directory dir;
  late AppDatabase db;
  late Library library;
  late Prefs prefs;
  late FakeEngine engine;
  late Player player;
  var clock = DateTime(2026, 12, 31, 12);

  Future<Track> track(String title, {String artist = 'Nora', String? genre, String? album, int seconds = 200, double? gain}) => library.add(NewTrack(
        id: shortHash('$title|$artist').padRight(64, '0'),
        ext: 'mp3',
        size: 1000,
        name: '$title.mp3',
        tags: AudioTags('mp3')
          ..title = title
          ..artist = artist
          ..genre = genre
          ..album = album
          ..gain = gain
          ..duration = Duration(seconds: seconds),
      ));

  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fourmusic');
    db = AppDatabase.memory();
    clock = DateTime(2026, 12, 31, 12);
    library = await Library.open(db, AppPaths(dir), now: () => clock.millisecondsSinceEpoch);
    prefs = Prefs(db);
    await prefs.load();
    await prefs.setFlag('lecture_continue', false);
    engine = FakeEngine();
    player = Player(library, prefs, engine, random: math.Random(3), now: () => clock);
  });
  tearDown(() async {
    await player.dispose();
    await pumpEventQueue();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  String? now() => player.current?.title;
  String? prepared() => engine.next == null ? null : library.track(player.queue.items.firstWhere((i) => i.key == engine.next!.key).trackId)?.title;

  test('lecture, enchaînement et fin de file', () async {
    final list = [for (final t in ['A', 'B', 'C']) await track(t)];
    await player.playAll(list, index: 0, origin: 'Essai');
    expect((now(), prepared(), engine.playing), ('A', 'B', true));
    engine.finish();
    expect((now(), prepared()), ('B', 'C'));
    engine.finish();
    expect((now(), prepared()), ('C', null));
    engine.finish();
    await pumpEventQueue();
    expect((now(), engine.playing, player.position.value), ('C', false, Duration.zero));
    expect(engine.opened, 1);
    await player.play();
    expect(engine.playing, isTrue);
  });

  test('suivant, précédent et retour au début', () async {
    await player.playAll([for (final t in ['A', 'B', 'C']) await track(t)], index: 1);
    await player.previous();
    expect(now(), 'A');
    await player.next();
    await player.next();
    expect(now(), 'C');
    engine.run(const Duration(seconds: 30));
    await player.previous();
    expect((now(), engine.position), ('C', Duration.zero));
    await player.next();
    expect(now(), 'C');
  });

  test('changer la file prépare le bon morceau', () async {
    final list = [for (final t in ['A', 'B', 'C', 'D']) await track(t)];
    await player.playAll(list.sublist(0, 3), index: 0);
    await player.playNext([list[3]]);
    expect(prepared(), 'D');
    player.moveUpcoming(2, 0);
    expect(prepared(), 'C');
    player.removeFromQueue(player.queue.upcoming.first.key);
    expect(prepared(), 'D');
    player.setRepeat(RepeatMode.one);
    expect(prepared(), 'A');
    engine.finish();
    expect((now(), prepared()), ('A', 'A'));
    player.setRepeat(RepeatMode.off);
    player.clearUpcoming();
    expect(prepared(), null);
    player.setRepeat(RepeatMode.all);
    expect(prepared(), 'A');
    expect(engine.opened, 1);
  });

  test('un morceau supprimé quitte la file', () async {
    final list = [for (final t in ['A', 'B', 'C']) await track(t)];
    await player.playAll(list, index: 0);
    await library.discard([list[1].id]);
    expect(prepared(), 'C');
    await library.discard([list[0].id]);
    await pumpEventQueue();
    expect((now(), engine.playing), ('C', true));
    await library.discard([list[2].id]);
    await pumpEventQueue();
    expect((now(), engine.state), (null, EngineState.idle));
  });

  test('une écoute compte après trente secondes, une seule fois', () async {
    final list = [await track('A'), await track('B', seconds: 20)];
    await player.playAll(list, index: 0);
    engine.run(const Duration(seconds: 20));
    await player.seek(const Duration(seconds: 150));
    engine.run(const Duration(seconds: 5));
    await pumpEventQueue();
    expect(library.track(list[0].id)!.plays, 0);
    engine.run(const Duration(seconds: 40));
    await pumpEventQueue();
    expect(library.track(list[0].id)!.plays, 1);
    engine.finish();
    engine.run(const Duration(seconds: 11));
    await pumpEventQueue();
    // Un morceau court compte à la moitié.
    expect(library.track(list[1].id)!.plays, 1);
    final history = await library.history();
    expect(history.map((h) => h.listenedMs).reduce(math.max), 65000);
  });

  test('volume égal : on baisse, jamais on ne pousse', () async {
    expect(Player.levelFor(20), 1);
    expect(Player.levelFor(-10), closeTo(.501, .001));
    final list = [await track('A', gain: -10), await track('B', gain: 3)];
    await player.playAll(list, index: 0);
    expect(engine.volume, closeTo(.501, .001));
    engine.finish();
    expect(engine.volume, 1);
    await player.setVolume(.5);
    expect(engine.volume, .25);
    await player.toggleMute();
    expect(engine.volume, 0);
    await player.toggleMute();
    expect(engine.volume, .25);
    await prefs.setFlag('volume_egal', false);
    await player.previous();
    expect(engine.volume, .25);
  });

  test('minuteur : fin du morceau', () async {
    await player.playAll([await track('A'), await track('B')], index: 0);
    player.sleepAfterTrack();
    expect((player.sleeping, prepared()), (true, null));
    engine.finish();
    await pumpEventQueue();
    expect((now(), engine.playing, player.sleeping), ('B', false, false));
  });

  testWidgets('minuteur : le son baisse puis s\'arrête', (tester) async {
    await tester.runAsync(() async => player.playAll([await track('A', gain: 10)], index: 0));
    player.sleepIn(const Duration(minutes: 15));
    expect(player.sleepAt, DateTime(2026, 12, 31, 12, 15));
    await tester.pump(const Duration(minutes: 14, seconds: 51));
    expect(engine.volume, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(engine.volume, inExclusiveRange(0, 1));
    await tester.pump(const Duration(seconds: 5));
    expect((engine.playing, player.sleeping, engine.volume), (false, false, 1.0));
    player.sleepIn(const Duration(minutes: 5));
    player.sleepIn(null);
    expect(player.sleeping, isFalse);
  });

  test('un fichier illisible est sauté, plusieurs arrêtent la lecture', () async {
    await player.playAll([for (var i = 0; i < 8; i++) await track('T$i')], index: 0);
    engine.fail();
    await pumpEventQueue();
    expect((now(), player.problem.value), ('T1', 'Impossible de lire « T0 »'));
  });

  test('la file et la position reviennent au démarrage', () async {
    final list = [for (final t in ['A', 'B', 'C']) await track(t)];
    await player.playAll(list, index: 1, origin: 'Essai');
    engine.run(const Duration(seconds: 42));
    await player.pause();
    await pumpEventQueue();
    final fresh = Prefs(db);
    await fresh.load();
    final again = FakeEngine();
    final second = Player(library, fresh, again);
    await second.restore();
    expect((second.current!.title, again.position, again.playing), ('B', const Duration(seconds: 42), false));
    expect((second.queue.origin, second.queue.length), ('Essai', 3));
    await second.dispose();
  });

  test('lecture continue : des titres proches après la file', () async {
    final a = await track('A', genre: 'Jazz');
    for (var i = 0; i < 12; i++) {
      await track('J$i', artist: 'Duo $i', genre: 'Jazz');
      await track('R$i', artist: 'Groupe $i', genre: 'Rock');
    }
    await prefs.setFlag('lecture_continue', true);
    await player.playAll([a], index: 0);
    final next = player.queue.upcoming;
    expect(next.length, 10);
    expect(next.every((i) => i.suggested), isTrue);
    expect({for (final i in next) i.trackId}.length, 10);
    final jazz = next.where((i) => library.track(i.trackId)!.genre == 'Jazz').length;
    expect(jazz, greaterThan(5));
    player.setRepeat(RepeatMode.all);
    expect(player.queue.upcoming, isEmpty);
  });

  test('mix du jour : stables dans la journée, sans doublon', () async {
    for (var i = 0; i < 30; i++) {
      await track('T$i', artist: 'Artiste ${i % 4}', genre: i.isEven ? 'Jazz' : 'Rock');
    }
    final day = DateTime(2026, 12, 31, 8);
    List<String> ids(Mix m) => [for (final t in m.tracks) t.id];
    final a = dailyMixes(library, today: day), b = dailyMixes(library, today: day);
    expect(a.map((m) => m.title), containsAll(['Mix du jour', 'Mix Artiste 0', 'Jazz', 'Rock']));
    for (var i = 0; i < a.length; i++) {
      expect(ids(a[i]), ids(b[i]), reason: a[i].title);
      expect(ids(a[i]).toSet().length, a[i].tracks.length, reason: a[i].title);
    }
    expect(ids(dailyMixes(library, today: day.add(const Duration(days: 1))).first), isNot(ids(a.first)));
    // Pas deux fois le même artiste à la suite dans le mix du jour.
    final first = a.first.tracks;
    final repeats = [for (var i = 1; i < first.length; i++) if (first[i].artist == first[i - 1].artist) i];
    expect(repeats.length, lessThan(4));
  });

  test('statistiques', () async {
    final a = await track('A', artist: 'Nora feat. Duo', album: 'Un'), b = await track('B', artist: 'Zed');
    final from = DateTime(2026, 12, 25), to = DateTime(2027);
    for (final (t, day) in [(a, 26), (a, 26), (b, 31), (a, 20)]) {
      await library.addPlay(t.id, DateTime(2026, 12, day, 10).millisecondsSinceEpoch, const Duration(minutes: 3));
    }
    final l = await listening(library, from, to);
    expect((l.plays, l.time), (3, const Duration(minutes: 9)));
    expect(l.tracks.first.item.title, 'A');
    expect(l.artists.map((r) => r.item.name).toSet(), {'Nora', 'Duo', 'Zed'});
    expect(l.albums.single.plays, 2);
    expect(l.perDay.length, 7);
    expect((l.perDay[1], l.perDay[6]), (const Duration(minutes: 6), const Duration(minutes: 3)));
  });
}
