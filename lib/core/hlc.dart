/// Horloge logique hybride : date chaque modification de façon à pouvoir
/// comparer deux appareils, même si leurs horloges sont un peu décalées.
library;

import 'dart:math' as math;

class Hlc implements Comparable<Hlc> {
  const Hlc(this.millis, this.counter, this.node);

  factory Hlc.parse(String text) {
    final p = text.split('-');
    if (p.length != 3) throw FormatException('Date de modification illisible', text);
    return Hlc(int.parse(p[0]), int.parse(p[1], radix: 16), p[2]);
  }

  final int millis;
  final int counter;

  /// Identifiant de l'appareil, qui départage deux dates identiques.
  final String node;

  /// Forme triable telle quelle par la base de données.
  @override
  String toString() =>
      '${millis.toString().padLeft(15, '0')}-${counter.toRadixString(16).padLeft(4, '0')}-$node';

  @override
  int compareTo(Hlc other) {
    var c = millis.compareTo(other.millis);
    if (c == 0) c = counter.compareTo(other.counter);
    return c != 0 ? c : node.compareTo(other.node);
  }

  @override
  bool operator ==(Object other) => other is Hlc && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(millis, counter, node);
}

class HlcClock {
  HlcClock(this.node, {int Function()? now, String? last})
      : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch) {
    if (last != null && last.isNotEmpty) {
      final h = Hlc.parse(last);
      _millis = h.millis;
      _counter = h.counter;
    }
  }

  final String node;
  final int Function() _now;
  int _millis = 0;
  int _counter = 0;

  /// Date suivante, toujours plus grande que toutes celles déjà vues.
  String next() {
    final wall = _now();
    if (wall > _millis) {
      _millis = wall;
      _counter = 0;
    } else {
      _bump();
    }
    return Hlc(_millis, _counter, node).toString();
  }

  /// Prend en compte une date venue d'un autre appareil.
  void observe(String remote) {
    final h = Hlc.parse(remote);
    // Une horloge folle, plus d'un jour en avance, ne doit pas entraîner la nôtre.
    if (h.millis > _now() + const Duration(days: 1).inMilliseconds) return;
    if (h.millis > _millis) {
      _millis = h.millis;
      _counter = h.counter;
    } else if (h.millis == _millis) {
      _counter = math.max(_counter, h.counter);
    }
  }

  void _bump() {
    _counter++;
    if (_counter > 0xffff) {
      _millis++;
      _counter = 0;
    }
  }
}

final _random = math.Random.secure();

/// Identifiant aléatoire de [bytes] octets, en hexadécimal.
String randomId([int bytes = 16]) {
  final out = StringBuffer();
  for (var i = 0; i < bytes; i++) {
    out.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return out.toString();
}
