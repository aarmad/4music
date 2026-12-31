/// 4music : ma musique, sur tous mes appareils.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/services.dart';
import 'core/paths.dart';
import 'platform/desktop.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  _licences();
  if (Platform.isAndroid) await _phone();

  AppPaths? paths;
  void note(Object e, StackTrace? s) {
    debugPrint('$e\n$s');
    _log(paths, e, s);
  }

  FlutterError.onError = (d) {
    FlutterError.presentError(d);
    _log(paths, d.exception, d.stack);
  };
  PlatformDispatcher.instance.onError = (e, s) {
    note(e, s);
    return true;
  };

  runApp(App(open: () async {
    paths ??= await AppPaths.open();
    final services = await Services.open(paths: paths);
    if (Desktop.here) await Desktop.attach(services, args);
    // Les choses du réseau attendent que l'appli soit bien ouverte.
    Timer(const Duration(seconds: 2), services.worker.start);
    if (kReleaseMode) Timer(const Duration(seconds: 8), () => unawaited(services.updater.start()));
    return services;
  }));
}

/// Bords transparents, icônes claires, et téléphone tenu droit.
Future<void> _phone() async {
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Color(0x00000000),
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0x00000000),
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
  ));
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  final view = PlatformDispatcher.instance.views.first;
  if (view.physicalSize.shortestSide / view.devicePixelRatio < 600) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }
}

/// Journal des erreurs, sur l'appareil seulement et jamais envoyé.
void _log(AppPaths? paths, Object error, StackTrace? stack) {
  if (paths == null) return;
  try {
    final file = paths.log;
    if (file.existsSync() && file.lengthSync() > 200000) file.deleteSync();
    file.writeAsStringSync('${DateTime.now().toIso8601String()}  $error\n${stack ?? ''}\n', mode: FileMode.append);
  } on FileSystemException {
    // Rien de plus à faire.
  }
}

void _licences() => LicenseRegistry.addLicense(() async* {
      for (final (name, file) in const [('Poppins', 'OFL-Poppins.txt'), ('Chromaprint', 'Chromaprint.txt'), ('KISS FFT', 'KissFFT.txt'), ('dr_libs', 'dr_libs.txt')]) {
        yield LicenseEntryWithLineBreaks([name], await rootBundle.loadString('assets/licences/$file'));
      }
    });
