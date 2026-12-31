/// Pages ouvertes dans le navigateur.
library;

import 'dart:io';

import 'android.dart';

Future<void> openPage(String url) async {
  if (!url.startsWith('https://')) return;
  if (Platform.isAndroid) return AndroidBridge.open(url);
  Platform.isWindows ? await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]) : await Process.run('xdg-open', [url]);
}
