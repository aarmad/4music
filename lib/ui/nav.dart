/// Déplacements dans l'appli : onglets, pages et panneaux.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'background.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'parts.dart';

/// Onglet ouvert, pages empilées dessus et grand lecteur.
class AppNav extends ChangeNotifier {
  /// Pages de la zone principale : elles laissent le lecteur visible.
  final pages = GlobalKey<NavigatorState>();

  int _tab = 0;
  int get tab => _tab;

  /// Recherche en cours, gardée quand on change d'onglet.
  final TextEditingController query = TextEditingController();
  final FocusNode queryFocus = FocusNode();

  /// Le grand lecteur est ouvert.
  final ValueNotifier<bool> player = ValueNotifier(false);

  /// Nombre de pages ouvertes par-dessus l'onglet.
  final ValueNotifier<int> depth = ValueNotifier(0);
  late final NavigatorObserver observer = _Depth(this);

  void go(int tab, {bool search = false}) {
    pages.currentState?.popUntil((r) => r.isFirst);
    player.value = false;
    if (tab != _tab) {
      _tab = tab;
      notifyListeners();
    }
    if (search) WidgetsBinding.instance.addPostFrameCallback((_) => queryFocus.requestFocus());
  }

  /// Ouvre une page par-dessus l'onglet.
  void push(Widget page) {
    player.value = false;
    pages.currentState?.push(FadeRoute<void>((_) => page));
  }

  /// Revient d'un pas. Rend faux quand il n'y a plus rien à fermer.
  Future<bool> back() async {
    if (player.value) {
      player.value = false;
      return true;
    }
    // La page ouverte peut avoir une recherche ou un choix à quitter d'abord.
    if (await pages.currentState?.maybePop() ?? false) return true;
    if (_tab != 0) {
      go(0);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    query.dispose();
    queryFocus.dispose();
    player.dispose();
    depth.dispose();
    super.dispose();
  }
}

class _Depth extends NavigatorObserver {
  _Depth(this.nav);

  final AppNav nav;
  int _count = -1;

  void _move(int by) {
    _count += by;
    // Le navigateur prévient parfois en pleine construction de l'écran.
    scheduleMicrotask(() => nav.depth.value = _count < 0 ? 0 : _count);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _move(1);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _move(-1);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _move(-1);
}

class NavScope extends InheritedWidget {
  const NavScope({super.key, required this.nav, required super.child});

  final AppNav nav;

  @override
  bool updateShouldNotify(NavScope old) => old.nav != nav;
}

extension NavOf on BuildContext {
  AppNav get nav => getInheritedWidgetOfExactType<NavScope>()!.nav;
}

/// Hauteur prise en haut par le logo, les boutons et les onglets.
double barSpace(BuildContext context) => Da.isWide(context) ? 74 : MediaQuery.paddingOf(context).top + 110;

/// Passage d'une page à l'autre sans toucher au décor : l'ancienne s'efface,
/// la nouvelle arrive en remontant un peu.
class FadeRoute<T> extends PageRoute<T> {
  FadeRoute(this.builder);

  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  bool get opaque => false;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  // Sur grand écran, la barre du haut reste visible au-dessus de la page.
  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => Builder(
        builder: (context) => Padding(padding: EdgeInsets.only(top: Da.isWide(context) ? barSpace(context) : 0), child: builder(context)),
      );

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      _Swap(shown: animation, covered: secondaryAnimation, child: child);
}

class _Swap extends StatelessWidget {
  const _Swap({required this.shown, required this.covered, required this.child});

  final Animation<double> shown, covered;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([shown, covered]),
        child: child,
        builder: (context, child) {
          final t = Da.curve.transform(shown.value);
          // La page du dessous disparaît dans le premier tiers.
          final o = t * (1 - (covered.value * 3).clamp(0.0, 1.0));
          return Offstage(
            offstage: covered.isCompleted,
            child: IgnorePointer(
              ignoring: covered.value > 0,
              child: Opacity(opacity: o, child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: child)),
            ),
          );
        },
      );
}

/// Page entière avec son propre décor, qui monte du bas.
class SeaRoute<T> extends PageRoute<T> {
  SeaRoute(this.builder);

  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => Da.slide;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => Sea(
        child: Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle(
            style: Da.text,
            child: SafeArea(child: Padding(padding: EdgeInsets.fromLTRB(14, 14, 14, MediaQuery.viewInsetsOf(context).bottom), child: Builder(builder: builder))),
          ),
        ),
      );

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: animation, curve: Da.panelCurve, reverseCurve: Curves.easeIn)),
        child: child,
      );
}

/// Ouvre une page annexe : plein écran sur téléphone, panneau à droite sur
/// grand écran.
Future<T?> openSheet<T>(BuildContext context, Widget page) => Da.isWide(context)
    ? showPanel<T>(context, builder: (_) => PanelScope(child: page))
    : Navigator.of(context, rootNavigator: true).push(SeaRoute<T>((_) => page));

/// Dit à une page qu'elle est dans un panneau.
class PanelScope extends InheritedWidget {
  const PanelScope({super.key, required super.child});

  static bool of(BuildContext context) => context.getInheritedWidgetOfExactType<PanelScope>() != null;

  @override
  bool updateShouldNotify(PanelScope old) => false;
}

/// Cadre d'une page annexe : titre, boutons, contenu et bouton du bas.
class Frame extends StatelessWidget {
  const Frame({super.key, required this.title, required this.child, this.actions = const [], this.bottom, this.onBack});

  final String title;
  final Widget child;
  final List<Widget> actions;
  final Widget? bottom;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final panel = PanelScope.of(context);
    final back = onBack ?? () => Navigator.maybePop(context);
    final head = Row(children: [
      if (!panel) ...[RoundButton(AppIcons.back, label: 'Retour', onTap: back), const SizedBox(width: 14)],
      Expanded(child: Semantics(header: true, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.panelTitle))),
      for (final a in actions) ...[const SizedBox(width: 8), a],
      if (panel) ...[const SizedBox(width: 8), RoundButton(AppIcons.close, label: 'Fermer', onTap: back)],
    ]);
    return Padding(
      padding: panel ? const EdgeInsets.all(14) : EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: EdgeInsets.only(left: panel ? 8 : 0), child: head),
          const SizedBox(height: 18),
          Expanded(child: child),
          if (bottom != null) Padding(padding: EdgeInsets.only(top: 12, bottom: panel ? 0 : 14), child: bottom),
        ],
      ),
    );
  }
}
