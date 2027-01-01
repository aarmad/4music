/// Ouvre chaque écran au format téléphone et ordinateur, sur une fausse
/// bibliothèque, et vérifie qu'aucun ne déborde ni ne plante.
/// Avec la variable `ECRANS=dossier`, garde aussi une image de chacun.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/app/app.dart';
import 'package:fourmusic/app/services.dart';
import 'package:fourmusic/core/paths.dart';
import 'package:fourmusic/data/database.dart';
import 'package:fourmusic/data/library.dart';
import 'package:fourmusic/import/importer.dart';
import 'package:fourmusic/import/tags.dart';
import 'package:fourmusic/player/play_queue.dart';
import 'package:fourmusic/ui/actions.dart';
import 'package:fourmusic/ui/add_page.dart';
import 'package:fourmusic/ui/basics.dart';
import 'package:fourmusic/ui/detail_page.dart';
import 'package:fourmusic/ui/lyrics_edit_page.dart';
import 'package:fourmusic/ui/nav.dart';
import 'package:fourmusic/ui/player_page.dart';
import 'package:fourmusic/ui/settings_page.dart';
import 'package:fourmusic/ui/shell.dart';
import 'package:fourmusic/ui/stats_page.dart';
import 'package:fourmusic/ui/track_page.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

final _out = Platform.environment['ECRANS'];

const _albums = [
  ('Rivages', 'Petit Large', 'Pop', 0xff1d4e89, 0xffff8c61, ['Marée basse', 'Un phare au loin', 'Sel et sable', 'La digue']),
  ('Minuit vingt', 'Tram Orange', 'Électro', 0xff2b0b3f, 0xffff3cac, ['Néon pâle', 'Dernier métro', 'Vitres embuées']),
  ('Dernier été', 'Les Volets Clairs', 'Pop', 0xffe8b04a, 0xff7a3b2e, ['Sous les platanes', 'Sieste', 'Le chemin de terre, celui qui longe la rivière jusqu\'au vieux moulin']),
  ('Carbone', 'Hélice', 'Rap', 0xff101418, 0xff8a94a0, ['Carbone', 'Sans filtre', 'Angle mort', 'Freins']),
  ('Kilomètre', 'Hélice', 'Rap', 0xff0b5d3b, 0xffd9f26a, ['Péage', 'Bande d\'arrêt', 'Aire de repos']),
  ('Dimanche', 'Nora Vell', 'Folk', 0xffb8c9d9, 0xff44546a, ['Café froid', 'Rideaux', 'Lundi peut attendre']),
];

const _words = '''[00:05.00]La mer s'est retirée sans bruit
[00:10.50]Et le sable garde nos pas
[00:16.00]Je compte les vagues à demi-voix
[00:21.00]Celle d'après sera pour toi
[00:27.00]
[00:33.00]Marée basse, marée basse
[00:38.00]Tout ce qu'on perd revient plus tard
[00:44.00]Marée basse, on se dépasse
[00:49.00]Et l'horizon n'a pas de retard
[00:56.00]Reste encore une heure ou deux
[01:01.00]Le vent finira bien par tomber''';

/// Pochette dessinée : dégradé, disque et vague.
Future<Uint8List> _cover(int a, int b) async {
  final rec = ui.PictureRecorder(), c = Canvas(rec);
  const r = Rect.fromLTWH(0, 0, 600, 600);
  c.drawRect(r, Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(500, 600), [Color(a), Color.lerp(Color(a), Color(b), .5)!]));
  c.drawCircle(const Offset(390, 220), 120, Paint()..color = Color(b));
  for (var i = 0; i < 4; i++) {
    final p = Path()..moveTo(0, 360 + i * 60);
    for (var x = 0; x <= 600; x += 20) {
      p.lineTo(x.toDouble(), 360 + i * 60 + 24 * math.sin(x / 70 + i));
    }
    c.drawPath(p..lineTo(600, 600)..lineTo(0, 600)..close(), Paint()..color = Color.lerp(Color(a), Color(b), .2 + i * .2)!.withValues(alpha: .7));
  }
  final image = await rec.endRecording().toImage(600, 600);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<Services> _open(Directory dir, FakeEngine engine, {bool empty = false}) async {
  final app = await Services.open(paths: AppPaths(dir), base: AppDatabase.memory(), engine: engine, session: false);
  if (empty) return app;
  final library = app.library, now = DateTime.now();
  final all = <Track>[];
  for (final (album, artist, genre, a, b, titles) in _albums) {
    final data = await _cover(a, b);
    final cover = await library.storeCover(data, shortHash(album).padRight(64, '0'));
    for (final (i, title) in titles.indexed) {
      all.add(await library.add(NewTrack(
        id: shortHash('$album$title').padRight(64, 'a'),
        ext: i.isEven ? 'flac' : 'mp3',
        size: 9000000 + i * 7000000,
        name: '0${i + 1} - $title.${i.isEven ? 'flac' : 'mp3'}',
        tags: AudioTags(i.isEven ? 'flac' : 'mp3')
          ..title = title
          ..artist = artist
          ..album = album
          ..genre = genre
          ..trackNo = i + 1
          ..year = 2019 + i
          ..bitrate = i.isEven ? 940 : 320
          ..sampleRate = 44100
          ..duration = Duration(seconds: 180 + i * 37),
        cover: cover,
      )));
    }
  }
  all.add(await library.add(NewTrack(id: shortHash('sans rien').padRight(64, 'a'), ext: 'mp3', size: 4200000, name: 'enregistrement 12.mp3', tags: AudioTags('mp3')..duration = const Duration(minutes: 2))));
  await library.setLyrics(all.first.id, LyricSource.file, _words);
  await library.setLyrics(all[1].id, LyricSource.file, 'Un phare au loin\nqui tourne\net tourne encore');
  await library.setFacts([all[5].id], Source.web, {Field.doubt: '1'});
  await library.favorite([for (final i in [0, 4, 7, 12]) all[i].id], true);
  await library.createPlaylist('Route de nuit', [for (final i in [4, 5, 10, 14, 0]) all[i].id]);
  await library.createPlaylist('Matin calme', [for (final i in [17, 18, 7]) all[i].id]);
  await library.createPlaylist('Vide');
  final random = math.Random(4);
  for (var day = 0; day < 40; day++) {
    for (var n = 0; n < random.nextInt(9); n++) {
      final t = all[(random.nextDouble() * random.nextDouble() * all.length).floor()];
      await library.addPlay(t.id, now.subtract(Duration(days: day, minutes: 20 + n * 41)).millisecondsSinceEpoch, t.duration * (.6 + random.nextDouble() * .4));
    }
  }
  return app;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUpAll(() async {
    final loader = FontLoader('Poppins');
    for (final f in ['Poppins-Medium', 'Poppins-SemiBold']) {
      loader.addFont(File('assets/fonts/$f.ttf').readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  });

  /// Un parcours : ouvre l'appli à cette taille et passe d'écran en écran.
  void tour(String name, Size size, double ratio, Future<void> Function(_Tour t) run, {bool empty = false, double text = 1}) => testWidgets(name, (tester) async {
        tester.view
          ..physicalSize = size * ratio
          ..devicePixelRatio = ratio;
        if (size.width < 500) tester.view.padding = FakeViewPadding(top: 30 * ratio, bottom: 16 * ratio);
        tester.platformDispatcher
          ..textScaleFactorTestValue = text
          ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
        // Les vraies ombres, pas les aplats des outils d'essai.
        debugDisableShadows = false;
        final problems = <String>[];
        final before = FlutterError.onError;
        final dir = Directory.systemTemp.createTempSync('fourmusic');
        final engine = FakeEngine();
        final t = _Tour(tester, name, engine);
        // Tout noter, et laisser l'outil d'essai suivre comme d'habitude.
        FlutterError.onError = (d) {
          final text = '${t.screen} : ${d.exceptionAsString().split('\n').first} ${d.context ?? ''} ${_where(d)}';
          if (!problems.contains(text)) {
            problems.add(text);
            debugPrint('>>> $name, $text');
          }
          before!(d);
        };
        try {
          t.app = (await tester.runAsync(() => _open(dir, engine, empty: empty)))!;
          await tester.pumpWidget(App(open: () async => t.app));
          await t.settle();
          await run(t);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 10));
          await tester.runAsync(t.app.close);
        } finally {
          FlutterError.onError = before;
          debugDisableShadows = true;
          tester.takeException();
          dir.deleteSync(recursive: true);
        }
        expect(problems, isEmpty, reason: problems.join('\n'));
      });

  Future<void> phone(_Tour t) async {
    final l = t.app.library, tracks = l.tracks;
    final star = tracks.firstWhere((x) => x.title == 'Marée basse');
    await t.shot('accueil');
    await t.app.player.playAll([star, ...tracks.where((x) => x != star)], index: 0, origin: 'Rivages', shuffled: false);
    t.engine.run(const Duration(seconds: 40));
    t.nav.go(1);
    await t.shot('titres');
    await t.tap('Albums');
    await t.shot('albums');
    await t.tap('Artistes');
    await t.shot('artistes');
    await t.tap('Titres');
    t.nav.query.text = 'mar';
    await t.shot('recherche');
    t.nav.query.text = 'zzzz';
    await t.shot('recherche-vide');
    t.nav.query.clear();
    t.nav.go(2);
    await t.shot('playlists');
    t.nav.push(DetailPage.album(l.albums.first.key));
    await t.shot('album');
    t.nav.go(0);
    await t.settle();
    t.nav.push(DetailPage.artist('Hélice'));
    await t.shot('artiste');
    t.nav.go(2);
    await t.settle();
    t.nav.push(DetailPage.playlist(l.playlists.firstWhere((p) => p.name == 'Route de nuit').id));
    await t.shot('playlist');
    t.nav.go(2);
    await t.settle();
    t.nav.push(DetailPage.smart(SmartList.toCheck));
    await t.shot('a-verifier');
    t.nav.go(2);
    await t.settle();
    t.nav.push(const StatsPage());
    await t.shot('ecoutes');
    t.nav.push(const HistoryPage());
    await t.shot('historique');
    t.nav.go(0);
    await t.settle();
    await t.app.library.favorite([star.id], true);
    await t.shot('accueil-lecture');
    t.nav.player.value = true;
    await t.shot('lecteur');
    await t.app.prefs.setFlag('paroles_en_grand', true);
    await t.shot('lecteur-paroles');
    await t.app.prefs.setFlag('paroles_en_grand', false);
    await t.app.player.next();
    await t.shot('lecteur-sans-paroles');
    openQueue(t.context);
    await t.shot('file');
    await t.close();
    showSleep(t.context);
    await t.shot('minuteur');
    await t.close();
    showTrackMenu(t.context, [star]);
    await t.shot('menu');
    await t.close();
    addToPlaylist(t.context, [star]);
    await t.shot('vers-playlist');
    await t.close();
    discardTracks(t.context, [star]);
    await t.shot('confirmer');
    await t.close();
    openSheet<void>(t.context, TrackPage(star.id));
    await t.shot('fiche');
    await t.close();
    openSheet<void>(t.context, ManyPage([for (final x in tracks.take(3)) x.id]));
    await t.shot('fiche-groupe');
    await t.close();
    openSheet<void>(t.context, LyricsEditPage(star.id));
    await t.shot('texte');
    await t.close();
    openSheet<void>(t.context, SyncPage(star.id, [for (final x in l.tracks.take(12)) x.title]));
    await t.shot('caler');
    await t.close();
    t.app.importer.items.addAll([
      ImportItem(const Incoming('Marée basse.flac', path: 'x'))..state = ItemState.added..trackId = star.id,
      ImportItem(const Incoming('Déjà là.mp3', path: 'x'))..state = ItemState.known..trackId = tracks[3].id,
      ImportItem(const Incoming('Dernier métro.mp3', path: 'x'))..state = ItemState.added..trackId = tracks.firstWhere((x) => x.toCheck).id,
      ImportItem(const Incoming('photo.mp3', path: 'x'))..state = ItemState.failed..message = "Ce n'est pas un MP3",
      ImportItem(const Incoming('Un nom de fichier vraiment très long pour voir.flac', path: 'x'))..state = ItemState.working,
      ImportItem(const Incoming('Sel et sable.flac', path: 'x')),
    ]);
    AddPage.show(t.context);
    await t.shot('ajouts');
    await t.close();
    t.app.importer.items.clear();
    await l.discard([for (final x in tracks.skip(2).take(3)) x.id]);
    openSheet<void>(t.context, const TrashPage());
    await t.shot('corbeille');
    await t.close();
    openSheet<void>(t.context, const SettingsPage());
    await t.shot('reglages');
    // Le choix s'allume sous le doigt.
    await t.tap('6 s');
    expect(t.tester.widget<Choice>(find.widgetWithText(Choice, '6 s')).on, isTrue);
    await t.app.prefs.set('fondu', null);
    await t.close();
    await t.app.prefs.set('acoustid_refus', 'appli');
    openSheet<void>(t.context, const KeysPage());
    await t.shot('cles');
    await t.close();
  }

  tour('telephone', const Size(390, 844), 2, phone);

  // Textes agrandis au maximum dans les réglages du téléphone.
  tour('grands-textes', const Size(390, 844), 2, phone, text: 2);

  tour('telephone-vide', const Size(360, 640), 2, empty: true, (t) async {
    await t.shot('accueil');
    t.nav.go(1);
    await t.shot('titres');
    t.nav.go(2);
    await t.shot('playlists');
    AddPage.show(t.context);
    await t.shot('ajouts');
    await t.close();
    t.nav.push(const StatsPage());
    await t.shot('ecoutes');
  });

  tour('petit-telephone', const Size(340, 600), 2, (t) async {
    final star = t.app.library.tracks.firstWhere((x) => x.title == 'Marée basse');
    await t.app.player.playAll([star], index: 0, origin: 'Un nom de liste assez long pour déborder', shuffled: false);
    await t.shot('accueil');
    t.nav.player.value = true;
    await t.shot('lecteur');
    openSheet<void>(t.context, TrackPage(star.id));
    await t.shot('fiche');
  });

  tour('ordinateur', const Size(1280, 800), 1.5, (t) async {
    final l = t.app.library, tracks = l.tracks;
    final star = tracks.firstWhere((x) => x.title == 'Marée basse');
    await t.shot('accueil-vide');
    await t.app.player.playAll([star, ...tracks.where((x) => x != star)], index: 0, origin: 'Rivages', shuffled: false);
    t.engine.run(const Duration(seconds: 40));
    await t.shot('accueil');
    t.nav.go(1);
    await t.shot('titres');
    await t.tap('Albums');
    await t.shot('albums');
    t.nav.push(DetailPage.album(l.albums.first.key));
    await t.shot('album');
    t.nav.go(2);
    await t.shot('playlists');
    t.nav.push(const StatsPage());
    await t.shot('ecoutes');
    t.nav.player.value = true;
    await t.shot('plein-ecran');
    openQueue(t.context);
    await t.shot('file');
    await t.close();
    t.nav.player.value = false;
    t.nav.go(1);
    await t.settle();
    openSheet<void>(t.context, TrackPage(star.id));
    await t.shot('fiche');
    await t.close();
    openSheet<void>(t.context, const SettingsPage());
    await t.shot('reglages');
    await t.close();
    showTrackMenu(t.context, [star], at: const Offset(500, 300));
    await t.shot('menu');
  });

  tour('boutons', const Size(1280, 800), 1, (t) async {
    // Chaque bouton suit la lecture, même lancée ou coupée d'ailleurs.
    final player = t.app.player;
    await player.playAll(t.app.library.tracks, index: 1, origin: 'Tous les titres', shuffled: false);
    Future<void> check(String where) async {
      await player.play();
      await t.settle();
      expect(find.bySemanticsLabel('Pause'), findsWidgets, reason: where);
      await player.pause();
      await t.settle();
      expect(find.bySemanticsLabel('Pause'), findsNothing, reason: where);
      player.setRepeat(Repeat.one);
      await t.settle();
      if (where != 'accueil') expect(find.bySemanticsLabel('Ce titre se répète'), findsOneWidget, reason: where);
      player.setRepeat(Repeat.off);
    }

    await check('accueil');
    t.nav.go(1);
    await check('panneau');
    t.nav.player.value = true;
    await check('plein écran');
  });

  tour('ordinateur-petit', const Size(900, 640), 1, (t) async {
    await t.app.player.playAll(t.app.library.tracks, index: 0, origin: 'Tous les titres', shuffled: false);
    await t.shot('accueil');
    t.nav.go(1);
    await t.shot('titres');
    t.nav.player.value = true;
    await t.shot('plein-ecran');
  });
}

/// Première ligne de l'appli dans la pile d'une erreur.
String _where(FlutterErrorDetails d) {
  final own = RegExp(r'package:fourmusic/(\S+)').firstMatch('${d.stack}\n$d');
  return own == null ? '' : '(${own.group(1)})';
}

class _Tour {
  _Tour(this.tester, this.name, this.engine);

  final WidgetTester tester;
  final String name;
  final FakeEngine engine;
  late final Services app;
  String screen = '';
  int _count = 0;

  BuildContext get context => tester.element(find.byType(Shell, skipOffstage: false));
  AppNav get nav => context.nav;

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      // Laisse les pochettes se lire et se décoder pour de vrai.
      await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: i < 3 ? 60 : 15)));
      await tester.pump(const Duration(milliseconds: 150));
      tester.takeException();
    }
  }

  Future<void> tap(String text) async {
    await tester.tap(find.text(text).last);
    await settle();
  }

  /// Ferme le panneau ou la page annexe du dessus.
  Future<void> close() async {
    Navigator.of(context, rootNavigator: true).pop();
    await settle();
  }

  Future<void> shot(String screen) async {
    this.screen = screen;
    _count++;
    await settle();
    if (_out == null) return;
    await tester.runAsync(() async {
      final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
      final view = tester.view;
      final image = await layer.toImage(Offset.zero & view.physicalSize);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name-${_count.toString().padLeft(2, '0')}-$screen.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
}
