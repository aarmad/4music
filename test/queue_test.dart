import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:fourmusic/core/rank.dart';
import 'package:fourmusic/player/play_queue.dart';

void main() {
  List<String> ids(Iterable<QueueItem> items) => [for (final i in items) i.trackId];
  PlayQueue queue() => PlayQueue(random: math.Random(4))..play(['a', 'b', 'c', 'd'], start: 1);

  group('file d\'attente', () {
    test('lecture simple, jusqu\'au bout', () {
      final q = queue();
      expect(q.current!.trackId, 'b');
      expect(ids(q.upcoming), ['c', 'd']);
      expect(q.advance(automatic: true), isTrue);
      expect(q.advance(automatic: true), isTrue);
      expect(q.current!.trackId, 'd');
      expect(q.advance(automatic: true), isFalse);
      expect(q.current!.trackId, 'd');
      expect(q.back(), isTrue);
      expect(q.current!.trackId, 'c');
    });

    test('répéter tout, répéter un', () {
      final q = queue()..repeat = RepeatMode.all;
      q.jumpTo(q.items.last.key);
      expect(q.advance(automatic: true), isTrue);
      expect(q.current!.trackId, 'a');
      expect(q.back(), isTrue);
      expect(q.current!.trackId, 'd');
      q.repeat = RepeatMode.one;
      expect(q.automaticNext!.key, q.current!.key);
      expect(q.manualNext!.trackId, 'a');
    });

    test('jouer ensuite et à la suite', () {
      final q = queue()..playNext(['x']);
      q
        ..addNext(['y'])
        ..playNext(['z']);
      expect(ids(q.items), ['a', 'b', 'z', 'x', 'y', 'c', 'd']);
      expect(q.current!.trackId, 'b');
    });

    test('ajout dans une file vide', () {
      final q = PlayQueue()..addNext(['x']);
      expect(q.current!.trackId, 'x');
    });

    test('aléatoire : rien ne se perd, l\'ordre revient', () {
      final q = PlayQueue(random: math.Random(1))..play([for (var i = 0; i < 40; i++) '$i'], start: 5);
      q.shuffle = true;
      expect(q.current!.trackId, '5');
      expect(q.index, 0);
      expect(ids(q.items).toSet().length, 40);
      expect(ids(q.items), isNot([for (var i = 0; i < 40; i++) '$i']));
      q.addNext(['x']);
      q.shuffle = false;
      expect(q.current!.trackId, '5');
      expect(q.upcoming.first.trackId, 'x');
      expect(ids(q.items)..remove('x'), [for (var i = 0; i < 40; i++) '$i']);
    });

    test('déplacer, retirer, vider', () {
      final q = PlayQueue()..play(['a', 'b', 'c', 'd', 'e']);
      q.moveUpcoming(0, 2);
      expect(ids(q.items), ['a', 'c', 'd', 'b', 'e']);
      q.moveUpcoming(3, 0);
      expect(ids(q.items), ['a', 'e', 'c', 'd', 'b']);
      q.moveUpcoming(0, 99);
      expect(ids(q.items), ['a', 'c', 'd', 'b', 'e']);
      q.removeKey(q.items[1].key);
      expect(ids(q.items), ['a', 'd', 'b', 'e']);
      q.removeKey(q.current!.key);
      expect(q.length, 4);
      q.clearUpcoming();
      expect(ids(q.items), ['a']);
    });

    test('morceau supprimé de la bibliothèque', () {
      final q = PlayQueue()..play(['a', 'b', 'b', 'c'], start: 1);
      expect(q.forget('b'), isTrue);
      expect(q.current!.trackId, 'c');
      expect(q.forget('a'), isFalse);
      expect(q.current!.trackId, 'c');
      expect(q.forget('c'), isTrue);
      expect(q.current, isNull);
      expect(q.isEmpty, isTrue);
    });

    test('enregistrée puis rétablie, sans les morceaux disparus', () {
      final q = queue()
        ..repeat = RepeatMode.all
        ..origin = 'Rivages';
      q.addNext(['x']);
      final saved = jsonDecode(jsonEncode(q.toJson())) as Map<String, Object?>;
      final again = PlayQueue()..restore(saved, (id) => id != 'c');
      expect(ids(again.items), ['a', 'b', 'x', 'd']);
      expect(again.current!.trackId, 'b');
      expect(again.repeat, RepeatMode.all);
      expect(again.origin, 'Rivages');
      again.addNext(['y']);
      expect({for (final i in again.items) i.key}.length, 5);
      final lost = PlayQueue()..restore(saved, (id) => id != 'b');
      expect(lost.current, isNotNull);
      expect((PlayQueue()..restore(saved, (_) => false)).current, isNull);
    });
  });

  group('rangs de playlist', () {
    test('toujours une place entre deux', () {
      final random = math.Random(7);
      final ranks = <String>[rankBetween(null, null)];
      for (var i = 0; i < 2000; i++) {
        final at = random.nextInt(ranks.length + 1);
        final r = rankBetween(at == 0 ? null : ranks[at - 1], at == ranks.length ? null : ranks[at]);
        ranks.insert(at, r);
      }
      expect([...ranks]..sort(), ranks);
      expect(ranks.toSet().length, ranks.length);
      expect(ranks.any((r) => r.endsWith('0')), isFalse);
    });

    test('insérer sans cesse au même endroit', () {
      var last = rankBetween(null, null);
      for (var i = 0; i < 300; i++) {
        final next = rankBetween(null, last);
        expect(next.compareTo(last), lessThan(0));
        last = next;
      }
      expect(() => rankBetween('b', 'a'), throwsArgumentError);
    });

    test('longue liste d\'un coup', () {
      final many = ranksAfter(null, 5000);
      expect([...many]..sort(), many);
      expect(many.toSet().length, 5000);
      final more = ranksAfter(many.last, 3);
      expect(more.first.compareTo(many.last), greaterThan(0));
      expect([...more]..sort(), more);
    });
  });
}
