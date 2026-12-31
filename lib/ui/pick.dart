/// Choix d'une image ou d'un fichier de paroles.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../import/importer.dart';
import '../import/tags.dart';
import '../platform/android.dart';
import 'basics.dart';

/// Ouvre une image et rend son contenu, ou `null` si on a renoncé.
Future<Uint8List?> pickImage(BuildContext context) async {
  final Uint8List data;
  final importer = context.app.importer;
  if (Platform.isAndroid) {
    final f = await AndroidBridge.pickOne('image/*');
    if (f == null) return null;
    data = await importer.readBytes(f);
  } else {
    final f = await openFile(
      acceptedTypeGroups: const [XTypeGroup(label: 'Images', extensions: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'])],
      confirmButtonText: 'Choisir',
    );
    if (f == null) return null;
    data = await f.readAsBytes();
  }
  if (imageExtension(data) != null) return data;
  if (context.mounted) Toast.show(context, 'Image illisible');
  return null;
}

/// Ouvre un `.lrc` ou un texte et rend son contenu.
Future<String?> pickLyrics(BuildContext context) async {
  final importer = context.app.importer;
  if (Platform.isAndroid) {
    final f = await AndroidBridge.pickOne('*/*');
    return f == null ? null : importer.readText(f);
  }
  final f = await openFile(
    acceptedTypeGroups: const [XTypeGroup(label: 'Paroles', extensions: ['lrc', 'txt'])],
    confirmButtonText: 'Choisir',
  );
  return f == null ? null : importer.readText(Incoming.file(f.path));
}
