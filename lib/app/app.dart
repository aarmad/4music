/// Racine de l'appli : thème, langue et ouverture de la bibliothèque.
library;

import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

import '../ui/background.dart';
import '../ui/basics.dart';
import '../ui/da.dart';
import '../ui/icons.dart';
import '../ui/logo.dart';
import '../ui/nav.dart';
import '../ui/parts.dart';
import '../ui/shell.dart';
import 'services.dart';

final ThemeData appTheme = ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Poppins',
  fontFamilyFallback: Da.text.fontFamilyFallback,
  colorScheme: const ColorScheme.dark(
    primary: Da.accent,
    onPrimary: Da.on,
    secondary: Da.accent2,
    onSecondary: Da.on,
    surface: Da.panel,
    onSurface: Da.ink,
    error: Da.danger,
  ),
  scaffoldBackgroundColor: Da.panel,
  splashFactory: NoSplash.splashFactory,
  textSelectionTheme: TextSelectionThemeData(cursorColor: Da.accent, selectionColor: Da.accent.withValues(alpha: .35), selectionHandleColor: Da.accent),
  tooltipTheme: TooltipThemeData(
    decoration: BoxDecoration(color: const Color(0xf51b252d), borderRadius: BorderRadius.circular(12), border: Border.all(color: Da.w13)),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    textStyle: Da.text.copyWith(fontSize: 13),
  ),
  scrollbarTheme: const ScrollbarThemeData(
    thumbColor: WidgetStatePropertyAll(Da.w20),
    thickness: WidgetStatePropertyAll(6),
    radius: Radius.circular(3),
    crossAxisMargin: 3,
    mainAxisMargin: 24,
  ),
);

/// Tout se fait glisser à la souris comme au doigt. Les listes qui en ont
/// besoin posent elles-mêmes leur barre de défilement.
class _Scroll extends MaterialScrollBehavior {
  const _Scroll();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

class App extends StatefulWidget {
  const App({super.key, required this.open});

  /// Ouvre la bibliothèque. Rappelée quand on réessaie après une erreur.
  final Future<Services> Function() open;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  final AppNav _nav = AppNav();
  Services? _services;
  Object? _error;

  @override
  void initState() {
    super.initState();
    // L'écran de démarrage du système reste en place jusqu'à la première
    // vraie image.
    WidgetsBinding.instance.deferFirstFrame();
    _open().whenComplete(WidgetsBinding.instance.allowFirstFrame);
  }

  Future<void> _open() async {
    try {
      final s = await widget.open();
      if (mounted) setState(() => _services = s);
    } on Object catch (e, s) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: s, library: 'ouverture'));
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _nav.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = _services;
    final app = MaterialApp(
      title: '4music',
      debugShowCheckedModeBanner: false,
      theme: appTheme,
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      scrollBehavior: const _Scroll(),
      // Les grands textes du téléphone sont suivis, sans sortir des cadres.
      builder: (_, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!),
      home: services == null ? _Start(error: _error, onRetry: _retry) : const Shell(),
    );
    if (services == null) return app;
    return AppScope(services: services, child: NavScope(nav: _nav, child: app));
  }

  void _retry() {
    setState(() => _error = null);
    _open();
  }
}

/// Ouverture, ou ce qui l'a empêchée.
class _Start extends StatelessWidget {
  const _Start({required this.error, required this.onRetry});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Sea(
        child: Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle(
            style: Da.text,
            child: Center(
              child: error == null
                  ? const Logo(size: 96)
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const EmptyState(icon: AppIcons.alert, text: "La bibliothèque ne s'ouvre pas"),
                        const SizedBox(height: 10),
                        Text('$error', textAlign: TextAlign.center, maxLines: 6, overflow: TextOverflow.ellipsis, style: Da.soft),
                        const SizedBox(height: 18),
                        WordButton('Réessayer', kind: ButtonKind.main, grow: false, onTap: onRetry),
                      ]),
                    ),
            ),
          ),
        ),
      );
}
