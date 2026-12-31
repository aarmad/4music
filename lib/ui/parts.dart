/// Pochettes, lignes de morceaux, panneaux, menus et boîtes de dialogue.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';

/// Pochette, ou carré gris avec une icône quand il n'y en a pas.
class Cover extends StatelessWidget {
  const Cover(this.name, {super.key, required this.size, this.radius, this.icon = AppIcons.note, this.label});

  final String? name;
  final double size;
  final double? radius;
  final AppIcons icon;
  final String? label;

  /// Arrondi de la maquette : 22,5 % pour les tuiles, 30 % pour les vignettes.
  double get _radius => radius ?? size * (size < 60 ? .3 : .225);

  @override
  Widget build(BuildContext context) {
    final file = context.library.cover(name);
    final blank = ColoredBox(color: Da.blank, child: Center(child: AppIcon(icon, size: math.min(64, size * .42), color: Da.w76, plain: size < 60)));
    return ClipRRect(
      borderRadius: BorderRadius.circular(_radius),
      child: SizedBox.square(dimension: size, child: file == null ? blank : CoverImage(name!, width: size, blank: blank, label: label)),
    );
  }
}

/// Image de pochette, décodée à la taille affichée pour ménager la mémoire.
class CoverImage extends StatelessWidget {
  const CoverImage(this.name, {super.key, required this.width, this.blank, this.label});

  final String name;
  final double width;
  final Widget? blank;
  final String? label;

  @override
  Widget build(BuildContext context) {
    // Quelques tailles fixes : la même pochette sert à plusieurs endroits.
    final wanted = width * MediaQuery.devicePixelRatioOf(context);
    final px = [96, 192, 384, 640, 1024, 1600].firstWhere((s) => s >= wanted, orElse: () => 1600);
    return Image(
      image: ResizeImage(FileImage(context.library.cover(name)!), width: px, height: px, policy: ResizeImagePolicy.fit),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      semanticLabel: label,
      excludeFromSemantics: label == null,
      errorBuilder: (_, _, _) => blank ?? const ColoredBox(color: Da.blank),
      frameBuilder: (_, child, frame, sync) => sync
          ? child
          : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: Da.fast, child: child),
    );
  }
}

/// Quatre pochettes en carré, pour une playlist ou un mix.
class Mosaic extends StatelessWidget {
  const Mosaic(this.covers, {super.key, required this.size, this.radius, this.icon = AppIcons.queue});

  final List<String> covers;
  final double size;
  final double? radius;
  final AppIcons icon;

  @override
  Widget build(BuildContext context) {
    if (covers.length < 4) return Cover(covers.firstOrNull, size: size, radius: radius, icon: icon);
    final half = size / 2;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius ?? size * (size < 60 ? .3 : .225)),
      child: SizedBox.square(
        dimension: size,
        child: Wrap(children: [for (final c in covers.take(4)) SizedBox.square(dimension: half, child: CoverImage(c, width: half))]),
      ),
    );
  }
}

/// Trois barres qui bougent : ce morceau est en cours.
class Bars extends StatefulWidget {
  const Bars({super.key, required this.moving, this.size = 19, this.color = Da.accent});

  final bool moving;
  final double size;
  final Color color;

  @override
  State<Bars> createState() => _BarsState();
}

class _BarsState extends State<Bars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Bars old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.moving && !MediaQuery.disableAnimationsOf(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(size: Size.square(widget.size), painter: _BarsPainter(_c, widget.moving, widget.color)));
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.time, this.moving, this.color) : super(repaint: time);

  final Animation<double> time;
  final bool moving;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / 4.4, paint = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      final t = time.value * 2 * math.pi;
      final h = moving ? .35 + .55 * (.5 + .5 * math.sin(t * (i + 1) + i * 1.9)) : const [.45, .8, .6][i];
      final height = size.height * h;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * w * 1.6 + w * .1, size.height - height, w, height), Radius.circular(w / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.moving != moving || old.color != color;
}

/// Ligne d'une liste de morceaux.
class TrackRow extends StatelessWidget {
  const TrackRow(
    this.track, {
    super.key,
    required this.onTap,
    this.onMenu,
    this.onLongPress,
    this.subtitle,
    this.place,
    this.picking = false,
    this.picked = false,
    this.trailing,
    this.showAlbum = false,
    this.count,
  });

  static const height = 54.0;

  final Track track;
  final VoidCallback onTap;

  /// Ouvre le menu du morceau ; la position est celle de la souris.
  final void Function(Offset? at)? onMenu;
  final VoidCallback? onLongPress;
  final String? subtitle;

  /// Remplace la pochette par un numéro de piste.
  final int? place;

  /// Plusieurs morceaux sont en train d'être choisis.
  final bool picking, picked;
  final Widget? trailing;
  final bool showAlbum;

  /// Nombre d'écoutes, à la place de la durée.
  final int? count;

  @override
  Widget build(BuildContext context) {
    final player = context.player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final now = player.current?.id == track.id;
        final Widget lead;
        if (picking) {
          lead = SizedBox.square(
            dimension: 38,
            child: Center(
              child: AnimatedContainer(
                duration: Da.fast,
                width: 28,
                height: 28,
                decoration: BoxDecoration(shape: BoxShape.circle, color: picked ? Da.accent : Da.w14),
                child: picked ? const Center(child: AppIcon(AppIcons.check, size: 18, color: Da.on, plain: true)) : null,
              ),
            ),
          );
        } else if (now) {
          lead = Stack(alignment: Alignment.center, children: [
            Cover(track.cover, size: 38),
            Container(width: 38, height: 38, decoration: BoxDecoration(color: const Color(0x99081218), borderRadius: BorderRadius.circular(11.4))),
            Bars(moving: player.playing),
          ]);
        } else if (place != null) {
          lead = SizedBox(width: 38, child: Text('$place', textAlign: TextAlign.center, style: Da.time));
        } else {
          lead = Cover(track.cover, size: 38);
        }
        final by = subtitle ?? track.by;
        final album = showAlbum && MediaQuery.sizeOf(context).width >= 1100;
        return Tap(
          onTap: onTap,
          onLongPress: onLongPress,
          onMenu: onMenu == null ? null : (at) => onMenu!(at),
          selected: picking ? picked : now,
          label: '${track.title}, $by, ${clock(track.duration)}',
          builder: (context, lit) => AnimatedContainer(
            duration: Da.fast,
            height: height,
            padding: EdgeInsets.only(left: 10, right: onMenu == null && trailing == null ? 10 : 2),
            decoration: BoxDecoration(color: picked ? Da.w14 : (lit ? Da.w20 : const Color(0x00ffffff)), borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                lead,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: now ? Da.row.copyWith(color: Da.accent, fontWeight: FontWeight.w600) : Da.row),
                      Text(by, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.rowSoft),
                    ],
                  ),
                ),
                if (album) ...[
                  const SizedBox(width: 14),
                  SizedBox(width: 220, child: Text(track.album ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.rowSoft)),
                ],
                // Des largeurs fixes gardent la colonne des albums alignée.
                SizedBox(
                  width: album ? 50 : null,
                  child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.end, children: [
                    if (track.toCheck) const Padding(padding: EdgeInsets.only(left: 8), child: AppIcon(AppIcons.alert, size: 17, color: Da.alert, plain: true)),
                    if (track.isFavorite) const Padding(padding: EdgeInsets.only(left: 8), child: AppIcon(AppIcons.heartFull, size: 17, color: Da.accent, plain: true)),
                  ]),
                ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(minWidth: album ? 48 : 0),
                  child: Text(count == null ? clock(track.duration) : number(count!), textAlign: TextAlign.right, style: Da.time),
                ),
                if (trailing != null)
                  trailing!
                else if (onMenu != null && !picking)
                  Builder(
                    builder: (context) => PlainButton(AppIcons.more, label: 'Plus', iconSize: 19, size: 40, onTap: () => onMenu!(_under(context))),
                  )
                else if (picking)
                  const SizedBox(width: 10),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Juste sous un bouton, pour y accrocher son menu.
Offset? _under(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  return box?.localToGlobal(Offset(box.size.width, box.size.height));
}

Offset? menuSpot(BuildContext context) => _under(context);

/// Panneau : monte du bas sur téléphone, vient de la droite sur grand écran.
Future<T?> showPanel<T>(BuildContext context, {required WidgetBuilder builder, double width = 500}) =>
    Navigator.of(context, rootNavigator: true).push(_PanelRoute<T>(builder, width, context.app));

class _PanelRoute<T> extends PopupRoute<T> {
  _PanelRoute(this.builder, this.width, this.services);

  final WidgetBuilder builder;
  final double width;
  final Services services;

  @override
  Color get barrierColor => Da.paper.withValues(alpha: .6);
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Fermer';
  @override
  Duration get transitionDuration => Da.slide;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final size = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context), keys = MediaQuery.viewInsetsOf(context);
    final wide = size.width >= 700;
    final panel = Surface(
      radius: 34,
      color: const Color(0xf51b252d),
      child: DefaultTextStyle(style: Da.text, child: Material(type: MaterialType.transparency, child: Builder(builder: builder))),
    );
    if (wide) {
      return Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 14 + safe.top, 14, 14 + math.max(safe.bottom, keys.bottom)),
          child: SizedBox(width: math.min(width, size.width - 28), height: double.infinity, child: panel),
        ),
      );
    }
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 14 + safe.top, 8, 8 + math.max(safe.bottom, keys.bottom)),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: SizedBox(width: double.infinity, child: panel)),
      ),
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final t = CurvedAnimation(parent: animation, curve: Da.panelCurve, reverseCurve: Curves.easeIn);
    return SlideTransition(position: Tween(begin: wide ? const Offset(1, 0) : const Offset(0, 1), end: Offset.zero).animate(t), child: child);
  }
}

/// Tête d'un panneau : titre et bouton pour fermer. Sur téléphone, un geste
/// vers le bas ferme aussi.
class PanelHead extends StatelessWidget {
  const PanelHead(this.title, {super.key, this.action, this.back = false});

  final String title;
  final Widget? action;
  final bool back;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 250) Navigator.maybePop(context);
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 14, 10),
          child: Row(children: [
            Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.panelTitle)),
            if (action != null) ...[action!, const SizedBox(width: 8)],
            RoundButton(back ? AppIcons.back : AppIcons.close, label: 'Fermer', onTap: () => Navigator.maybePop(context)),
          ]),
        ),
      );
}

class MenuItem {
  const MenuItem(this.icon, this.text, this.run, {this.danger = false, this.on = false});

  final AppIcons icon;
  final String text;
  final VoidCallback run;
  final bool danger, on;
}

/// Menu d'actions : feuille en bas sur téléphone, petite fenêtre près de la
/// souris sur ordinateur.
Future<void> showActions(BuildContext context, List<MenuItem> items, {Offset? at, Widget? head}) async {
  final size = MediaQuery.sizeOf(context);
  final picked = at != null && size.width >= 700
      ? await Navigator.of(context, rootNavigator: true).push(_MenuRoute(items, at))
      : await showPanel<MenuItem>(
          context,
          builder: (context) => SoftEdges(child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(10),
            children: [
              if (head != null) ...[Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 10), child: head), const Divider(height: 9, thickness: 1, color: Da.w13)],
              for (final i in items) _MenuLine(i, 50, () => Navigator.pop(context, i)),
            ],
          )),
        );
  picked?.run();
}

class _MenuLine extends StatelessWidget {
  const _MenuLine(this.item, this.height, this.onTap, {this.first = false});

  final MenuItem item;
  final double height;
  final VoidCallback onTap;
  final bool first;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        autofocus: first,
        radius: 14,
        builder: (_, lit) => AnimatedContainer(
          duration: Da.fast,
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: lit ? Da.w20 : const Color(0x00ffffff), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            AppIcon(item.icon, size: 22, color: item.danger ? Da.alert : (item.on ? Da.accent : null)),
            const SizedBox(width: 14),
            Expanded(child: Text(item.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: item.danger ? Da.alert : null))),
            if (item.on) const AppIcon(AppIcons.check, size: 18, color: Da.accent, plain: true),
          ]),
        ),
      );
}

class _MenuRoute extends PopupRoute<MenuItem> {
  _MenuRoute(this.items, this.at);

  final List<MenuItem> items;
  final Offset at;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Fermer';
  @override
  Duration get transitionDuration => const Duration(milliseconds: 120);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    const width = 268.0, line = 42.0;
    final size = MediaQuery.sizeOf(context);
    final height = math.min(items.length * line + 16, size.height - 28);
    final left = (at.dx + width > size.width - 14 ? at.dx - width : at.dx).clamp(14.0, size.width - width - 14);
    final top = at.dy.clamp(14.0, size.height - height - 14);
    return Stack(children: [
      Positioned(
        left: left,
        top: top,
        width: width,
        height: height,
        child: FadeTransition(
          opacity: animation,
          child: DecoratedBox(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 24, offset: Offset(0, 6))]),
            child: Surface(
              radius: 22,
              color: const Color(0xfa1b252d),
              child: DefaultTextStyle(
                style: Da.text,
                child: ListView(padding: const EdgeInsets.all(8), children: [
                  for (final (i, item) in items.indexed) _MenuLine(item, line, () => Navigator.pop(context, item), first: i == 0),
                ]),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Demande une confirmation. Le texte dit ce qu'on risque de perdre.
Future<bool> confirm(BuildContext context, {required String title, required String text, required String yes, bool danger = true}) async {
  final ok = await Navigator.of(context, rootNavigator: true).push(_DialogRoute<bool>(
    (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Da.panelTitle),
        const SizedBox(height: 10),
        Text(text, style: Da.text.copyWith(color: Da.w84)),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(child: WordButton('Annuler', autofocus: true, onTap: () => Navigator.pop(context, false))),
          const SizedBox(width: 10),
          Expanded(child: WordButton(yes, kind: danger ? ButtonKind.danger : ButtonKind.main, onTap: () => Navigator.pop(context, true))),
        ]),
      ],
    ),
  ));
  return ok ?? false;
}

/// Demande un nom.
Future<String?> askName(BuildContext context, {required String title, required String yes, String initial = '', String hint = 'Nom'}) {
  final text = TextEditingController(text: initial)..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return Navigator.of(context, rootNavigator: true).push(_DialogRoute<String>((context) {
    void done() {
      final name = clean(text.text);
      if (name != null) Navigator.pop(context, name);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Da.panelTitle),
        const SizedBox(height: 16),
        InputField(controller: text, hint: hint, autofocus: true, onSubmitted: (_) => done()),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: WordButton('Annuler', onTap: () => Navigator.pop(context))),
          const SizedBox(width: 10),
          Expanded(
            child: ListenableBuilder(
              listenable: text,
              builder: (_, _) => WordButton(yes, kind: ButtonKind.main, onTap: clean(text.text) == null ? null : done),
            ),
          ),
        ]),
      ],
    );
  }));
}

class _DialogRoute<T> extends PopupRoute<T> {
  _DialogRoute(this.builder);

  final WidgetBuilder builder;

  @override
  Color get barrierColor => Da.paper.withValues(alpha: .7);
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Fermer';
  @override
  Duration get transitionDuration => const Duration(milliseconds: 160);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => SafeArea(
        child: AnimatedPadding(
          duration: Da.fast,
          padding: const EdgeInsets.all(14) + EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween(begin: .96, end: 1.0).animate(CurvedAnimation(parent: animation, curve: Da.curve)),
                  child: Surface(
                    radius: 30,
                    color: const Color(0xfa1b252d),
                    padding: const EdgeInsets.all(26),
                    child: DefaultTextStyle(style: Da.text, child: Material(type: MaterialType.transparency, child: SingleChildScrollView(child: Builder(builder: builder)))),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Phrase au centre d'une page vide, avec l'action utile.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text, this.action, this.onAction, this.second, this.onSecond});

  final AppIcons icon;
  final String text;
  final String? action, second;
  final VoidCallback? onAction, onSecond;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 64),
              const SizedBox(height: 16),
              Text(text, textAlign: TextAlign.center, style: Da.section),
              if (action != null) ...[const SizedBox(height: 22), WordButton(action!, kind: ButtonKind.main, grow: false, onTap: onAction)],
              if (second != null) ...[const SizedBox(height: 10), WordButton(second!, grow: false, onTap: onSecond)],
            ],
          ),
        ),
      );
}
