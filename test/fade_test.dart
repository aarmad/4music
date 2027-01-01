import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/player/engine.dart';
import 'package:fourmusic/player/fade_engine.dart';

import 'support.dart';

const one = Sound(1, 'un'), two = Sound(2, 'deux'), three = Sound(3, 'trois');

void main() {
  late List<FakeEngine> made;
  late Duration wish;
  late FadeEngine fade;
  late List<int> advanced;

  // Dans l'essai lui-même : le temps simulé ne fait avancer que ce qui y est né.
  void start() {
    made = [];
    wish = const Duration(seconds: 6);
    advanced = [];
    fade = FadeEngine(() {
      final e = FakeEngine()..duration = const Duration(seconds: 60);
      made.add(e);
      return e;
    }, () => wish);
    fade.advanced.listen(advanced.add);
  }

  void fading(String name, Future<void> Function(WidgetTester t) body) => testWidgets(name, (t) {
        start();
        return body(t);
      });

  fading('sans fondu, un seul lecteur enchaîne lui-même', (t) async {
    wish = Duration.zero;
    await fade.open(one, two, play: true);
    made.single.run(const Duration(seconds: 59));
    await t.pump();
    expect(made, hasLength(1));
    expect(made.single.next, two);
    made.single.finish();
    await t.pump();
    expect(advanced, [2]);
  });

  fading('la durée lue dans le fichier sert quand le lecteur se tait', (t) async {
    await fade.open(const Sound(1, 'un', length: Duration(seconds: 30)), two, play: true);
    made.first
      ..duration = null
      ..run(const Duration(seconds: 21));
    await t.pump();
    made.first.run(const Duration(seconds: 4));
    await t.pump();
    expect(advanced, [2]);
    await fade.pause();
  });

  fading('les deux morceaux se croisent', (t) async {
    await fade.setVolume(.8);
    await fade.open(one, two, play: true);
    expect(made.single.next, isNull, reason: 'il ne doit pas enchaîner tout seul');
    made.first.run(const Duration(seconds: 49));
    await t.pump();
    expect(made, hasLength(1));
    made.first.run(const Duration(seconds: 2));
    await t.pump();
    expect(made.last.now, two);
    expect(made.last.playing, isFalse);
    expect(made.last.volume, 0);
    made.first.run(const Duration(seconds: 3));
    await t.pump();
    expect(advanced, [2]);
    expect(fade.playing, isTrue);
    expect(made.first.playing && made.last.playing, isTrue);
    await fade.setVolume(.4);
    await t.pump(const Duration(seconds: 3));
    expect(made.first.volume, closeTo(.8 * .707, .02));
    expect(made.last.volume, closeTo(.4 * .707, .02));
    await t.pump(const Duration(seconds: 4));
    expect(made.first.state, EngineState.idle);
    expect(made.last.volume, .4);
    // Et le relais se refait dans l'autre sens.
    await fade.setNext(three);
    made.last.run(const Duration(seconds: 55));
    await t.pump();
    made.last.run(const Duration(seconds: 1));
    await t.pump();
    expect(advanced, [2, 3]);
    expect(made, hasLength(2));
    expect(made.first.now, three);
    await t.pump(const Duration(seconds: 7));
    expect(made.last.state, EngineState.idle);
  });

  Future<void> cross(WidgetTester t) async {
    await fade.open(one, two, play: true);
    made.first.run(const Duration(seconds: 52));
    await t.pump();
    made.first.run(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 1));
    expect(advanced, [2]);
  }

  fading('pause, déplacement et autre morceau terminent le fondu', (t) async {
    await cross(t);
    await fade.pause();
    expect(made.first.state, EngineState.idle);
    expect(made.last.playing, isFalse);
    expect(made.last.volume, 1);
    await fade.play();
    expect(made.first.playing, isFalse);

    advanced.clear();
    await fade.open(three, null, play: true);
    expect(made.last.now, three);
    made.last.run(const Duration(seconds: 59));
    await t.pump();
    expect(advanced, isEmpty, reason: 'rien après : pas de fondu');
  });

  fading('une coupure du système pendant le fondu', (t) async {
    await cross(t);
    await made.last.pause();
    await t.pump();
    expect(made.first.state, EngineState.idle);
    expect(fade.playing, isFalse);
  });

  fading('le suivant change ou disparaît avant le fondu', (t) async {
    await fade.open(one, two, play: true);
    made.first.run(const Duration(seconds: 51));
    await t.pump();
    expect(made.last.now, two);
    await fade.setNext(three);
    made.first.run(const Duration(seconds: 1));
    await t.pump();
    expect(made.last.now, three);
    await fade.setNext(null);
    made.first.run(const Duration(seconds: 7));
    await t.pump();
    expect(advanced, isEmpty);
    expect(made.last.playing, isFalse);
  });

  fading('réglage changé en cours de morceau', (t) async {
    wish = Duration.zero;
    await fade.open(one, two, play: true);
    expect(made.single.next, two);
    wish = const Duration(seconds: 6);
    made.single.run(const Duration(seconds: 1));
    await t.pump();
    expect(made.single.next, isNull);
    wish = Duration.zero;
    made.single.run(const Duration(seconds: 1));
    await t.pump();
    expect(made.single.next, two);
  });
}
