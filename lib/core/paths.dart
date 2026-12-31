/// Dossiers de l'appli. Rien n'est jamais écrit ailleurs.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AppPaths {
  AppPaths(this.root) {
    for (final d in [audio, covers, temp]) {
      d.createSync(recursive: true);
    }
  }

  /// Windows : `%LOCALAPPDATA%\4music`. Android : dossier privé de l'appli.
  /// La variable `FOURMUSIC_DATA` choisit un autre dossier, pour les essais.
  static Future<AppPaths> open() async {
    final env = Platform.environment;
    final forced = env['FOURMUSIC_DATA'];
    if (forced != null && forced.isNotEmpty) return AppPaths(Directory(forced));
    if (Platform.isWindows) {
      final local = env['LOCALAPPDATA'];
      if (local != null) return AppPaths(Directory(p.join(local, '4music')));
    }
    if (Platform.isLinux) {
      final data = env['XDG_DATA_HOME'];
      final base = data != null && data.isNotEmpty ? data : p.join(env['HOME'] ?? '.', '.local', 'share');
      return AppPaths(Directory(p.join(base, '4music')));
    }
    return AppPaths(await getApplicationSupportDirectory());
  }

  final Directory root;

  Directory get audio => Directory(p.join(root.path, 'audio'));
  Directory get covers => Directory(p.join(root.path, 'covers'));

  /// Copies en cours. Vidé à chaque démarrage.
  Directory get temp => Directory(p.join(root.path, 'temp'));
  File get database => File(p.join(root.path, 'bibliotheque.db'));
  File get log => File(p.join(root.path, 'journal.txt'));

  File audioFile(String id, String ext) => File(p.join(audio.path, id.substring(0, 2), '$id.$ext'));
  File coverFile(String name) => File(p.join(covers.path, name));

  void clearTemp() {
    try {
      for (final e in temp.listSync()) {
        e.deleteSync(recursive: true);
      }
    } on FileSystemException {
      // Un fichier encore ouvert partira la prochaine fois.
    }
  }

  /// Place prise par un dossier, en octets.
  static Future<int> sizeOf(Directory dir) async {
    var total = 0;
    if (!dir.existsSync()) return 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }
}
