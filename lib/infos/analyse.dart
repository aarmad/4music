/// Empreinte audio et volume perçu d'un fichier, calculés par
/// `native/analyse.cpp`. Le fichier est seulement lu.
library;

import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

final class _Result extends Struct {
  @Double()
  external double seconds;

  @Double()
  external double loudness;

  external Pointer<Utf8> print;
}

@Native<Int32 Function(Pointer<Utf8>, Int32, Pointer<_Result>)>(symbol: 'fm_analyse')
external int _analyse(Pointer<Utf8> path, int wanted, Pointer<_Result> out);

@Native<Void Function(Pointer<_Result>)>(symbol: 'fm_release')
external void _release(Pointer<_Result> out);

class Analysis {
  const Analysis({required this.duration, this.print, this.loudness});

  /// Durée lue. Elle s'arrête à deux minutes si seule l'empreinte est demandée.
  final Duration duration;

  /// Empreinte audio Chromaprint, pour AcoustID.
  final String? print;

  /// Volume perçu, en LUFS. `null` pour un fichier muet ou trop court.
  final double? loudness;

  /// Correction de volume, selon la même référence que les tags ReplayGain 2.
  double? get gain => loudness == null ? null : -18 - loudness!;
}

/// Rend `null` si le fichier est illisible. Le calcul se fait à part, sans
/// ralentir l'affichage.
Future<Analysis?> analyse(String path, {bool print = false, bool loudness = false}) =>
    Isolate.run(() => analyseNow(path, print: print, loudness: loudness), debugName: 'analyse');

Analysis? analyseNow(String path, {bool print = false, bool loudness = false}) {
  final name = path.toNativeUtf8(), out = calloc<_Result>();
  try {
    if (_analyse(name, (print ? 1 : 0) | (loudness ? 2 : 0), out) != 0) return null;
    final r = out.ref;
    return Analysis(
      duration: Duration(microseconds: (r.seconds * 1e6).round()),
      print: r.print == nullptr ? null : r.print.toDartString(),
      loudness: r.loudness.isFinite ? r.loudness : null,
    );
  } finally {
    _release(out);
    calloc.free(out);
    malloc.free(name);
  }
}
