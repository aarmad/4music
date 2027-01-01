/// Réglages de l'appareil, gardés en mémoire et écrits dans la base.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'database.dart';

class Prefs extends ChangeNotifier {
  Prefs(this._db);

  final AppDatabase _db;
  final Map<String, String> _values = {};

  Future<void> load() async {
    for (final s in await _db.select(_db.settings).get()) {
      _values[s.name] = s.value;
    }
  }

  String? text(String name) => _values[name];

  Future<void> set(String name, String? value, {bool quiet = false}) async {
    if (_values[name] == value) return;
    if (value == null) {
      _values.remove(name);
      if (!quiet) notifyListeners();
      await (_db.delete(_db.settings)..where((s) => s.name.equals(name))).go();
    } else {
      _values[name] = value;
      if (!quiet) notifyListeners();
      await _db.into(_db.settings).insertOnConflictUpdate(Setting(name: name, value: value));
    }
  }

  /// Prévient les écrans après plusieurs changements silencieux.
  void changed() => notifyListeners();

  bool flag(String name, {bool or = false}) => _values[name] == null ? or : _values[name] == '1';
  Future<void> setFlag(String name, bool on) => set(name, on ? '1' : '0');

  Map<String, Object?>? json(String name) {
    final t = _values[name];
    if (t == null) return null;
    try {
      return (jsonDecode(t) as Map).cast<String, Object?>();
    } on Object {
      return null;
    }
  }

  // --- Réglages nommés ---

  /// Recherche des infos et pochettes sur Internet.
  bool get findInfos => flag('chercher_infos', or: true);

  /// Recherche des paroles sur LRCLIB.
  bool get findLyrics => flag('chercher_paroles', or: true);

  /// Même volume d'un morceau à l'autre.
  bool get evenVolume => flag('volume_egal', or: true);

  /// À la fin de la file, continue avec des morceaux proches.
  bool get endless => flag('lecture_continue', or: true);

  /// Fondu entre deux morceaux, en secondes. Zéro : aucun.
  int get fade => (int.tryParse(_values['fondu'] ?? '') ?? 0).clamp(0, 12);

  /// Installe les mises à jour toutes seules.
  bool get autoUpdate => flag('maj_auto', or: true);

  double get volume => (double.tryParse(_values['volume'] ?? '') ?? 1).clamp(0, 1).toDouble();

  String? get acoustidKey => _values['acoustid_appli'];
  String? get acoustidUser => _values['acoustid_utilisateur'];
}
