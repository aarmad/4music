/// File d'attente : logique pure, sans son ni écran.
library;

import 'dart:math' as math;

enum RepeatMode { off, all, one }

/// Une place dans la file. Le même morceau peut y être plusieurs fois.
class QueueItem {
  const QueueItem(this.key, this.trackId, {this.asked = false, this.suggested = false});

  final int key;
  final String trackId;

  /// Ajouté à la main avec « Jouer ensuite » ou « À la suite » : il passe
  /// avant le reste de l'album ou de la playlist, et l'aléatoire n'y touche pas.
  final bool asked;

  /// Choisi par l'appli pour que la musique continue après la file.
  final bool suggested;

  Map<String, Object?> toJson() => {'k': key, 't': trackId, if (asked) 'a': 1, if (suggested) 's': 1};

  static QueueItem fromJson(Map<String, Object?> j) =>
      QueueItem(j['k']! as int, j['t']! as String, asked: j['a'] == 1, suggested: j['s'] == 1);
}

class PlayQueue {
  PlayQueue({math.Random? random}) : _random = random ?? math.Random();

  final math.Random _random;
  final List<QueueItem> _items = [];

  /// Ordre d'origine, pour le retrouver quand on coupe l'aléatoire.
  List<int> _natural = [];
  int _index = -1;
  int _nextKey = 1;
  bool _shuffle = false;
  RepeatMode repeat = RepeatMode.off;

  /// D'où vient la lecture : « Rivages », « Favoris »…
  String? origin;

  List<QueueItem> get items => List.unmodifiable(_items);
  int get index => _index;
  bool get shuffle => _shuffle;
  bool get isEmpty => _items.isEmpty;
  int get length => _items.length;
  QueueItem? get current => _index >= 0 && _index < _items.length ? _items[_index] : null;
  List<QueueItem> get upcoming => _index < 0 ? items : List.unmodifiable(_items.skip(_index + 1));
  List<QueueItem> get past => List.unmodifiable(_items.take(math.max(0, _index)));

  QueueItem _make(String id, {bool asked = false}) => QueueItem(_nextKey++, id, asked: asked);

  /// Remplace la file. En aléatoire sans [start], le premier est tiré au sort.
  void play(List<String> ids, {int? start, String? from, bool? shuffled}) {
    _items
      ..clear()
      ..addAll(ids.map(_make));
    _natural = [for (final i in _items) i.key];
    origin = from;
    if (shuffled != null) _shuffle = shuffled;
    if (_items.isEmpty) {
      _index = -1;
      return;
    }
    if (_shuffle) {
      _index = start ?? _random.nextInt(_items.length);
      _shuffleAround();
    } else {
      _index = (start ?? 0).clamp(0, _items.length - 1);
    }
  }

  void _shuffleAround() {
    final now = current;
    if (now == null) return;
    final rest = [..._items]..removeAt(_index);
    rest.shuffle(_random);
    _items
      ..clear()
      ..add(now)
      ..addAll(rest);
    _index = 0;
  }

  set shuffle(bool on) {
    if (on == _shuffle) return;
    _shuffle = on;
    final now = current;
    if (now == null) return;
    if (on) {
      // Les morceaux demandés à la main gardent leur place, juste après.
      final asked = [for (final i in upcoming) if (i.asked) i];
      final rest = [for (final i in _items) if (i.key != now.key && !asked.contains(i)) i]..shuffle(_random);
      _items
        ..clear()
        ..add(now)
        ..addAll(asked)
        ..addAll(rest);
      _index = 0;
    } else {
      final place = {for (var i = 0; i < _natural.length; i++) _natural[i]: i};
      final asked = [for (final i in upcoming) if (!place.containsKey(i.key)) i];
      final base = [for (final i in _items) if (place.containsKey(i.key)) i]
        ..sort((a, b) => place[a.key]!.compareTo(place[b.key]!));
      _items
        ..clear()
        ..addAll(base);
      if (!place.containsKey(now.key)) _items.insert(0, now);
      _index = _items.indexWhere((i) => i.key == now.key);
      _items.insertAll(_index + 1, asked);
    }
  }

  /// Juste après le morceau en cours.
  void playNext(List<String> ids) => _insert(ids, _index + 1);

  /// Après les morceaux déjà demandés, avant le reste de l'album.
  void addNext(List<String> ids) {
    var at = _index + 1;
    while (at < _items.length && _items[at].asked) {
      at++;
    }
    _insert(ids, at);
  }

  /// Prolonge la file avec des morceaux proches.
  void suggest(List<String> ids) {
    final made = [for (final id in ids) QueueItem(_nextKey++, id, suggested: true)];
    _items.addAll(made);
    _natural.addAll(made.map((i) => i.key));
    if (_index < 0 && _items.isNotEmpty) _index = 0;
  }

  /// Retire les morceaux ajoutés par l'appli qui restent à jouer.
  void dropSuggestions() {
    final gone = {for (final i in upcoming) if (i.suggested) i.key};
    _items.removeWhere((i) => gone.contains(i.key));
    _natural.removeWhere(gone.contains);
  }

  void _insert(List<String> ids, int at) {
    final made = [for (final id in ids) _make(id, asked: true)];
    _items.insertAll(at.clamp(0, _items.length), made);
    if (_index < 0 && _items.isNotEmpty) _index = 0;
  }

  /// Rend vrai si la lecture passe à un autre morceau.
  bool jumpTo(int key) {
    final i = _items.indexWhere((e) => e.key == key);
    if (i < 0 || i == _index) return false;
    _index = i;
    return true;
  }

  /// Déplace un morceau à venir. [from] et [to] comptent à partir du suivant.
  void moveUpcoming(int from, int to) {
    final base = _index + 1, n = _items.length - base;
    if (from < 0 || from >= n) return;
    final item = _items.removeAt(base + from);
    _items.insert(base + to.clamp(0, n - 1), item);
  }

  void removeKey(int key) {
    final i = _items.indexWhere((e) => e.key == key);
    if (i < 0 || i == _index) return;
    _items.removeAt(i);
    _natural.remove(key);
    if (i < _index) _index--;
  }

  /// Retire un morceau supprimé de la bibliothèque. Rend vrai si c'était celui
  /// en cours : la lecture passe alors au suivant.
  bool forget(String trackId) {
    final now = current;
    final hit = now?.trackId == trackId;
    var at = _index;
    if (hit) {
      while (at < _items.length && _items[at].trackId == trackId) {
        at++;
      }
    }
    final keep = at < _items.length && at >= 0 ? _items[at].key : null;
    _items.removeWhere((e) => e.trackId == trackId);
    final keys = {for (final e in _items) e.key};
    _natural.removeWhere((k) => !keys.contains(k));
    if (_items.isEmpty) {
      _index = -1;
    } else {
      final i = _items.indexWhere((e) => e.key == keep);
      _index = i >= 0 ? i : _items.length - 1;
    }
    return hit;
  }

  void clearUpcoming() {
    if (_index < 0) return;
    _items.removeRange(_index + 1, _items.length);
    final keys = {for (final e in _items) e.key};
    _natural.removeWhere((k) => !keys.contains(k));
  }

  void shuffleUpcoming() {
    if (_index < 0) return;
    final rest = _items.sublist(_index + 1)..shuffle(_random);
    _items.replaceRange(_index + 1, _items.length, rest);
  }

  /// Morceau qui suivra tout seul, ou `null` à la fin.
  QueueItem? get automaticNext {
    if (repeat == RepeatMode.one) return current;
    return manualNext;
  }

  /// Morceau joué par le bouton « suivant ».
  QueueItem? get manualNext {
    if (_items.isEmpty) return null;
    if (_index + 1 < _items.length) return _items[_index + 1];
    return repeat == RepeatMode.off ? null : _items.first;
  }

  QueueItem? get previous {
    if (_items.isEmpty) return null;
    if (_index > 0) return _items[_index - 1];
    return repeat == RepeatMode.all ? _items.last : null;
  }

  /// Avance d'un morceau. Rend faux à la fin de la file.
  bool advance({required bool automatic}) {
    final to = automatic ? automaticNext : manualNext;
    if (to == null) return false;
    _index = _items.indexWhere((e) => e.key == to.key);
    return true;
  }

  bool back() {
    final to = previous;
    if (to == null) return false;
    _index = _items.indexWhere((e) => e.key == to.key);
    return true;
  }

  Map<String, Object?> toJson() => {
        'items': [for (final i in _items) i.toJson()],
        'natural': _natural,
        'index': _index,
        'shuffle': _shuffle,
        'repeat': repeat.name,
        if (origin != null) 'origin': origin,
      };

  /// Rétablit une file enregistrée, sans les morceaux que [exists] refuse.
  void restore(Map<String, Object?> json, bool Function(String id) exists) {
    final all = [for (final j in json['items']! as List) QueueItem.fromJson((j as Map).cast())];
    final at = json['index']! as int;
    final now = at >= 0 && at < all.length ? all[at] : null;
    _items
      ..clear()
      ..addAll(all.where((i) => exists(i.trackId)));
    final keys = {for (final i in _items) i.key};
    _natural = [for (final k in json['natural']! as List) if (keys.contains(k)) k as int];
    _nextKey = keys.fold(0, math.max) + 1;
    _shuffle = json['shuffle'] == true;
    repeat = RepeatMode.values.asNameMap()[json['repeat']] ?? RepeatMode.off;
    origin = json['origin'] as String?;
    final i = now == null ? -1 : _items.indexWhere((e) => e.key == now.key);
    _index = i >= 0 ? i : (_items.isEmpty ? -1 : math.min(math.max(at, 0), _items.length - 1));
  }
}
