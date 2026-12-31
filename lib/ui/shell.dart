/// Coque de l'appli : onglets, petit lecteur, grand lecteur, dépôt de
/// fichiers et raccourcis du clavier.
library;

import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../import/importer.dart';
import '../platform/android.dart';
import '../platform/desktop.dart';
import '../update/updater.dart';
import 'actions.dart';
import 'add_page.dart';
import 'background.dart';
import 'basics.dart';
import 'da.dart';
import 'home_page.dart';
import 'icons.dart';
import 'logo.dart';
import 'nav.dart';
import 'player_page.dart';
import 'playlists_page.dart';
import 'settings_page.dart';
import 'tracks_page.dart';
import 'wide_player.dart';

const _tabs = ['Accueil', 'Titres', 'Playlists'];

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  /// 0 : grand lecteur en bas, invisible. 1 : ouvert.
  late final AnimationController _sheet = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
  late final AppNav _nav = context.nav;
  late final Services _app = context.app;
  final List<StreamSubscription<Object?>> _watch = [];
  bool _over = false;
  AppLifecycleListener? _life;
  Timer? _away;
  Future<void> _opening = Future.value();
  DateTime _opened = DateTime(0);

  static final bool _desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    _nav.player.addListener(_follow);
    _app.player.problem.addListener(_tell);
    _app.player.addListener(_close);
    if (_desktop) {
      HardwareKeyboard.instance.addHandler(_key);
      _watch.add(Desktop.opened.listen((paths) async => _open(await Importer.expand(paths))));
    } else {
      unawaited(AndroidBridge.listen().then((shared) {
        _watch.add(shared.listen((files) {
          if (!mounted) return;
          files.any((f) => f.play) ? _open(files) : receiveFiles(context, files);
        }));
      }));
      _life = AppLifecycleListener(
        onHide: () => _away = Timer(const Duration(seconds: 5), _hidden),
        onResume: () {
          _away?.cancel();
          AndroidBridge.waiting = false;
          _app.worker.wake();
        },
      );
    }
  }

  /// Écran quitté et musique arrêtée : le bon moment pour se mettre à jour.
  /// Android ferme alors l'appli, et la suivante s'ouvre à jour.
  Future<void> _hidden() async {
    final updater = _app.updater;
    bool free() => mounted && updater.ready && _app.prefs.autoUpdate && !_app.player.playing && _app.importer.left == 0 && !AndroidBridge.waiting;
    if (free() && await AndroidBridge.alone() && free()) await updater.apply(relaunch: false);
  }

  @override
  void dispose() {
    _life?.dispose();
    _away?.cancel();
    if (_desktop) HardwareKeyboard.instance.removeHandler(_key);
    for (final s in _watch) {
      unawaited(s.cancel());
    }
    _nav.player.removeListener(_follow);
    _app.player.problem.removeListener(_tell);
    _app.player.removeListener(_close);
    _sheet.dispose();
    super.dispose();
  }

  void _follow() {
    final open = _nav.player.value;
    if (open && _app.player.current == null) {
      _nav.player.value = false;
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheet.value = open ? 1 : 0;
    } else {
      unawaited(_sheet.animateTo(open ? 1 : 0, curve: Da.panelCurve));
    }
  }

  /// Plus rien à jouer : le grand lecteur se referme.
  void _close() {
    if (_app.player.current == null && _nav.player.value) _nav.player.value = false;
  }

  void _tell() {
    final text = _app.player.problem.value;
    if (text != null && mounted) Toast.show(context, text);
  }

  /// « Ouvrir avec 4music » : chaque demande attend la fin de la précédente.
  void _open(List<Incoming> files) {
    final now = DateTime.now(), more = now.difference(_opened).inSeconds < 3;
    _opened = now;
    _opening = _opening.then((_) => _play(files, more: more)).catchError((Object e) => debugPrint('Ouverture : $e'));
  }

  /// Ajoute les morceaux puis les joue. L'Explorateur envoie une sélection
  /// fichier par fichier : les suivants ([more]) passent à la suite.
  Future<void> _play(List<Incoming> files, {required bool more}) async {
    final items = await _app.importer.add(files);
    if (!mounted) return;
    final tracks = _app.library.pick([for (final i in items) if (!i.source.isLyrics) ?i.trackId]);
    if (tracks.isEmpty) return AddPage.show(context);
    if (more && _app.player.current != null) return _app.player.addNext(tracks);
    await _app.player.playAll(tracks, origin: 'Ajouts');
    if (mounted && !Da.isWide(context)) _nav.player.value = true;
  }

  Future<void> _receive(List<String> paths) async {
    final files = await Importer.expand(paths);
    if (!mounted) return;
    files.isEmpty ? Toast.show(context, 'Aucun MP3 ni FLAC ici') : receiveFiles(context, files);
  }

  // --- Clavier ----------------------------------------------------------------

  /// Raccourcis de l'ordinateur. Rien ne se passe pendant une saisie.
  bool _key(KeyEvent e) {
    if (e is KeyUpEvent || !mounted) return false;
    final at = FocusManager.instance.primaryFocus?.context;
    final typing = at?.findAncestorWidgetOfExactType<EditableText>() != null;
    final keys = HardwareKeyboard.instance, ctrl = keys.isControlPressed || keys.isMetaPressed;
    if (keys.isAltPressed || keys.isShiftPressed) return false;
    final player = _app.player, k = e.logicalKey;
    final alone = ModalRoute.of(context)?.isCurrent ?? true;
    if (ctrl) {
      switch (k) {
        case LogicalKeyboardKey.arrowRight when !typing:
          player.next();
        case LogicalKeyboardKey.arrowLeft when !typing:
          player.previous();
        case LogicalKeyboardKey.arrowUp:
          player.setVolume(player.volume + .05);
        case LogicalKeyboardKey.arrowDown:
          player.setVolume(player.volume - .05);
        case LogicalKeyboardKey.keyF || LogicalKeyboardKey.keyK when alone:
          _nav.go(1, search: true);
        case LogicalKeyboardKey.keyO when alone:
          pickFiles(context);
        case LogicalKeyboardKey.keyL when alone:
          _nav.player.value = !_nav.player.value;
        case LogicalKeyboardKey.keyM when !typing:
          player.toggleMute();
        case LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1 when alone:
          _nav.go(0);
        case LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2 when alone:
          _nav.go(1);
        case LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3 when alone:
          _nav.go(2);
        default:
          return false;
      }
      return true;
    }
    switch (k) {
      // Un bouton atteint au clavier garde la barre d'espace pour lui.
      case LogicalKeyboardKey.space when !typing && at?.findAncestorWidgetOfExactType<Tap>() == null:
        if (e is KeyDownEvent) player.toggle();
        return true;
      case LogicalKeyboardKey.escape when alone && e is KeyDownEvent:
        if (typing) {
          _nav.query.clear();
          FocusManager.instance.primaryFocus?.unfocus();
          return true;
        }
        unawaited(_nav.back());
        return true;
      default:
        return false;
    }
  }

  // --- Écran ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final page = PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) async {
        if (did || await _nav.back()) return;
        if (Platform.isAndroid) unawaited(AndroidBridge.toBackground());
      },
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: Da.text,
          child: AnimatedBuilder(
            animation: _sheet,
            builder: (context, below) {
              final open = _sheet.value == 1, shut = _sheet.value == 0;
              return Stack(fit: StackFit.expand, children: [
                // Rien ne sert de dessiner ce que le lecteur recouvre.
                Offstage(offstage: open, child: TickerMode(enabled: !open, child: below!)),
                if (!shut)
                  LayoutBuilder(
                    builder: (context, box) => Transform.translate(
                      offset: Offset(0, box.maxHeight * (1 - _sheet.value)),
                      child: _PullDown(sheet: _sheet, onClose: () => _nav.player.value = false, onStay: _follow, child: const _BigPlayer()),
                    ),
                  ),
              ]);
            },
            child: Sea(child: _Below(sheet: _sheet)),
          ),
        ),
      ),
    );
    if (!_desktop) return page;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (d) {
        setState(() => _over = false);
        unawaited(_receive([for (final f in d.files) f.path]));
      },
      child: Stack(fit: StackFit.expand, children: [
        page,
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _over ? 1 : 0,
            duration: Da.fast,
            child: Container(
              margin: const EdgeInsets.all(14),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Da.panel.withValues(alpha: .92), borderRadius: BorderRadius.circular(34), border: Border.all(color: Da.accent, width: 3)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [const AppIcon(AppIcons.plus, size: 48), const SizedBox(height: 14), Text('Dépose ta musique', style: Da.title)]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _BigPlayer extends StatelessWidget {
  const _BigPlayer();

  @override
  Widget build(BuildContext context) {
    void close() => context.nav.player.value = false;
    return Sea(child: Da.isWide(context) ? FullPlayer(onClose: close) : PlayerPage(onClose: close));
  }
}

/// Le doigt qui descend emmène le lecteur avec lui.
class _PullDown extends StatelessWidget {
  const _PullDown({required this.sheet, required this.onClose, required this.onStay, required this.child});

  final AnimationController sheet;
  final VoidCallback onClose, onStay;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onVerticalDragUpdate: (d) => sheet.value -= d.primaryDelta! / context.size!.height,
        onVerticalDragEnd: (d) => (d.primaryVelocity ?? 0) > 500 || sheet.value < .72 ? onClose() : onStay(),
        onVerticalDragCancel: onStay,
        child: child,
      );
}

/// Tout ce qui se trouve sous le grand lecteur.
class _Below extends StatelessWidget {
  const _Below({required this.sheet});

  final AnimationController sheet;

  @override
  Widget build(BuildContext context) {
    final nav = context.nav, wide = Da.isWide(context), safe = MediaQuery.paddingOf(context);
    final pages = Navigator(
      key: nav.pages,
      observers: [nav.observer],
      onGenerateRoute: (_) => _FirstRoute(),
    );
    if (wide) {
      return ListenableBuilder(
        listenable: Listenable.merge([nav, nav.depth, context.player]),
        builder: (context, _) {
          final side = context.player.current != null && (nav.tab != 0 || nav.depth.value > 0);
          return Stack(children: [
            Row(children: [
              Expanded(child: pages),
              AnimatedContainer(
                duration: Da.slide,
                curve: Da.curve,
                width: side ? SidePlayer.width + 24 : 0,
                child: side
                    ? ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: SidePlayer.width + 24,
                          maxWidth: SidePlayer.width + 24,
                          child: Padding(padding: EdgeInsets.fromLTRB(0, barSpace(context), 24, 24), child: const SidePlayer()),
                        ),
                      )
                    : null,
              ),
            ]),
            const Positioned(top: 0, left: 0, right: 0, child: _WideBar()),
          ]);
        },
      );
    }
    return Column(children: [
      Expanded(child: MediaQuery.removePadding(context: context, removeBottom: true, child: pages)),
      ListenableBuilder(
        listenable: context.player,
        builder: (context, _) {
          if (context.player.current == null) return SizedBox(height: safe.bottom);
          return GestureDetector(
            onVerticalDragUpdate: (d) => sheet.value -= d.primaryDelta! / MediaQuery.sizeOf(context).height,
            onVerticalDragEnd: (d) {
              final open = (d.primaryVelocity ?? 0) < -400 || (sheet.value > .28 && (d.primaryVelocity ?? 0) < 400);
              if (nav.player.value == open) {
                unawaited(sheet.animateTo(open ? 1 : 0, curve: Da.panelCurve));
              } else {
                nav.player.value = open;
              }
            },
            child: Padding(padding: EdgeInsets.fromLTRB(14, 4, 14, 14 + safe.bottom), child: MiniPlayer(onOpen: () => nav.player.value = true)),
          );
        },
      ),
    ]);
  }
}

/// Première page : les trois onglets.
class _FirstRoute extends PageRoute<void> {
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  bool get opaque => false;
  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => const _Stage();

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) => AnimatedBuilder(
        animation: secondaryAnimation,
        child: child,
        builder: (_, child) => Offstage(
          offstage: secondaryAnimation.isCompleted,
          child: IgnorePointer(ignoring: secondaryAnimation.value > 0, child: Opacity(opacity: 1 - (secondaryAnimation.value * 3).clamp(0.0, 1.0), child: child)),
        ),
      );
}

class _Stage extends StatefulWidget {
  const _Stage();

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  /// Un onglet n'est construit qu'à sa première ouverture, puis gardé.
  final Set<int> _seen = {};

  @override
  Widget build(BuildContext context) {
    final nav = context.nav, wide = Da.isWide(context);
    return ListenableBuilder(
      listenable: nav,
      builder: (context, _) {
        _seen.add(nav.tab);
        return Stack(children: [
          for (var i = 0; i < _tabs.length; i++)
            if (_seen.contains(i))
              Positioned.fill(
                key: ValueKey(i),
                child: _Tab(
                  on: nav.tab == i,
                  child: i == 0 ? const HomePage() : Padding(padding: EdgeInsets.only(top: barSpace(context)), child: i == 1 ? const TracksPage() : const PlaylistsPage()),
                ),
              ),
          if (!wide) const Positioned(top: 0, left: 0, right: 0, child: _PhoneBar()),
        ]);
      },
    );
  }
}

/// Un onglet, qui arrive en fondu et ne coûte rien quand il est caché.
class _Tab extends StatefulWidget {
  const _Tab({required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 200), value: 1);

  @override
  void didUpdateWidget(_Tab old) {
    super.didUpdateWidget(old);
    if (widget.on && !old.on) unawaited(_fade.forward(from: 0));
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Offstage(
        offstage: !widget.on,
        child: TickerMode(enabled: widget.on, child: FadeTransition(opacity: _fade, child: widget.child)),
      );
}

/// Ajouter et réglages, avec un point quand quelque chose se passe.
class _Tools extends StatelessWidget {
  const _Tools({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([context.app.importer, context.app.updater]),
        builder: (context, _) {
          final busy = context.app.importer.left > 0;
          final fresh = context.app.updater.ready || context.app.updater.phase == UpdatePhase.found;
          return Row(mainAxisSize: MainAxisSize.min, children: [
            if (wide) ...[
              WordButton('Ajouter', height: 42, grow: false, busy: busy, onTap: () => AddPage.show(context)),
              const SizedBox(width: 8),
              RoundButton(AppIcons.search, label: 'Chercher', onTap: () => context.nav.go(1, search: true)),
              const SizedBox(width: 8),
              RoundButton(AppIcons.gear, label: 'Réglages', badge: fresh, onTap: () => SettingsPage.show(context)),
            ] else ...[
              RoundButton(AppIcons.gear, label: 'Réglages', badge: fresh, onTap: () => SettingsPage.show(context)),
              const SizedBox(width: 8),
              RoundButton(AppIcons.plus, label: 'Ajouter', badge: busy, onTap: () => AddPage.show(context)),
            ],
          ]);
        },
      );
}

class _PhoneBar extends StatelessWidget {
  const _PhoneBar();

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(14, MediaQuery.paddingOf(context).top + 14, 14, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [Logo(), Spacer(), _Tools(wide: false)]),
          const SizedBox(height: 12),
          _Switcher(names: _tabs),
        ]),
      );
}

class _WideBar extends StatelessWidget {
  const _WideBar();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
        child: Row(children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Tap(onTap: () => context.nav.go(0), label: 'Accueil', radius: 21, builder: (_, _) => const Logo()),
            ),
          ),
          SizedBox(width: 292, child: _Switcher(names: _tabs)),
          const Expanded(child: Align(alignment: Alignment.centerRight, child: _Tools(wide: true))),
        ]),
      );
}

class _Switcher extends StatelessWidget {
  const _Switcher({required this.names});

  final List<String> names;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.nav,
        builder: (context, _) => Tabs(names, index: context.nav.tab, onPick: context.nav.go),
      );
}
