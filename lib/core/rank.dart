/// Rangs intercalables : entre deux rangs, on peut toujours en créer un autre.
/// Déplacer un morceau ne réécrit donc que lui, et deux appareils peuvent
/// réorganiser la même playlist sans se gêner.
library;

const _digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

/// Rang situé strictement entre [before] et [after]. `null` veut dire
/// « début » ou « fin » de la liste.
String rankBetween(String? before, String? after) {
  final a = before ?? '';
  if (after != null && a.compareTo(after) >= 0) {
    throw ArgumentError('Rangs dans le désordre : $before, $after');
  }
  final out = StringBuffer();
  var i = 0;
  var free = after == null;
  while (true) {
    final lo = i < a.length ? _digits.indexOf(a[i]) : 0;
    final hi = free ? _digits.length : (i < after!.length ? _digits.indexOf(after[i]) : _digits.length);
    if (lo == hi) {
      out.write(_digits[lo]);
      i++;
      continue;
    }
    final mid = (lo + hi) >> 1;
    if (mid > lo) {
      out.write(_digits[mid]);
      return out.toString();
    }
    // Pas de place à ce chiffre : on garde le bas et on cherche plus loin.
    out.write(_digits[lo]);
    free = true;
    i++;
  }
}

/// [n] rangs dans l'ordre, tous après [before]. Ils restent courts même pour
/// une longue liste.
List<String> ranksAfter(String? before, int n) {
  if (n <= 0) return const [];
  var width = 1, room = _digits.length;
  while (room < n + 2) {
    width++;
    room *= _digits.length;
  }
  // Un préfixe au-dessus de [before], puis des compteurs de largeur fixe.
  final prefix = before == null ? '' : rankBetween(before, null);
  final step = room ~/ (n + 1);
  return [
    for (var k = 1; k <= n; k++) _trim(prefix + _counter(k * step, width)),
  ];
}

String _counter(int value, int width) {
  final out = List.filled(width, '0');
  var v = value;
  for (var i = width - 1; i >= 0; i--) {
    out[i] = _digits[v % _digits.length];
    v ~/= _digits.length;
  }
  return out.join();
}

/// Un rang ne finit jamais par zéro : il n'y aurait plus de place avant lui.
String _trim(String s) {
  var end = s.length;
  while (end > 1 && s[end - 1] == '0') {
    end--;
  }
  return s.substring(0, end);
}
