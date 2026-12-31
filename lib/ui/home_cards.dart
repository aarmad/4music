/// Cartes de l'accueil sur grand écran.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../data/mixes.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'detail_page.dart';
import 'icons.dart';
import 'lyrics_view.dart';
import 'nav.dart';
import 'parts.dart';
import 'stats_page.dart';

class HomeCards extends StatelessWidget {
  const HomeCards({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.library,
        builder: (context, _) => LayoutBuilder(builder: (context, box) {
          const gap = 12.0;
          final w = (box.maxWidth - gap * 5) / 6, h = (box.maxHeight - gap) / 2;
          Widget at(int col, int row, int cols, int rows, Widget child) => Positioned(
                left: col * (w + gap),
                top: row * (h + gap),
                width: w * cols + gap * (cols - 1),
                height: h * rows + gap * (rows - 1),
                child: child,
              );
          final library = context.library;
          final toCheck = SmartList.toCheck.of(library).length;
          final week = DateTime.now().subtract(const Duration(days: 7)).millisecondsSinceEpoch;
          final fresh = library.tracks.where((t) => t.addedAt >= week).length;
          return Stack(children: [
            at(0, 0, 2, 1, const _Week()),
            at(2, 0, 2, 2, const _Playing()),
            at(4, 0, 2, 1, const _UpNext()),
            at(
              0,
              1,
              1,
              1,
              _Number(
                toCheck > 0 ? 'À vérifier' : 'Favoris',
                toCheck > 0 ? toCheck : library.favorites.length,
                toCheck > 0 ? 'infos ou paroles' : 'titres aimés',
                icon: toCheck > 0 ? AppIcons.alert : AppIcons.heartFull,
                color: toCheck > 0 ? Da.alert : null,
                onTap: () => context.nav.push(DetailPage.smart(toCheck > 0 ? SmartList.toCheck : SmartList.favorites)),
              ),
            ),
            at(1, 1, 1, 1, _Number('Cette semaine', fresh, fresh < 2 ? 'titre ajouté' : 'titres ajoutés', onTap: () => context.nav.push(DetailPage.smart(SmartList.added)))),
            at(4, 1, 2, 1, _Again(library)),
          ]);
        }),
      );
}

/// Carte cliquable.
class _Card extends StatelessWidget {
  const _Card({required this.child, this.onTap, this.title, this.icon});

  final Widget child;
  final VoidCallback? onTap;
  final String? title;
  final AppIcons? icon;

  @override
  Widget build(BuildContext context) {
    Widget body(bool lit) => Surface(
          color: lit ? const Color(0xcc3a4650) : null,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: SizedBox.expand(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (title != null)
                Row(children: [
                  if (icon != null) ...[AppIcon(icon!, size: 19), const SizedBox(width: 8)],
                  Expanded(child: Text(title!, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.bold.copyWith(color: Da.w84))),
                ]),
              Expanded(child: child),
            ]),
          ),
        );
    return onTap == null ? body(false) : Tap(onTap: onTap, radius: 28, builder: (_, lit) => body(lit));
  }
}

class _Number extends StatelessWidget {
  const _Number(this.title, this.value, this.detail, {this.icon, this.color, required this.onTap});

  final String title, detail;
  final int value;
  final AppIcons? icon;
  final Color? color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _Card(
        title: title,
        onTap: onTap,
        child: _Shrink(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 7),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[AppIcon(icon!, color: color), const SizedBox(width: 9)],
              Text(number(value), style: Da.section.copyWith(fontSize: 24, height: 1.2)),
            ]),
            const SizedBox(height: 2),
            Text(detail, style: Da.text.copyWith(color: Da.w76)),
          ]),
        ),
      );
}

/// Réduit un contenu trop haut ou trop large au lieu de le couper.
class _Shrink extends StatelessWidget {
  const _Shrink({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(alignment: Alignment.topLeft, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.topLeft, child: child));
}

/// Temps écouté ces sept derniers jours.
class _Week extends StatefulWidget {
  const _Week();

  @override
  State<_Week> createState() => _WeekState();
}

class _WeekState extends State<_Week> {
  Listening? _data;
  Library? _library;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_library != null) return;
    _library = context.library..addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _library?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    final data = await listening(_library!, DateTime(now.year, now.month, now.day - 6), DateTime(now.year, now.month, now.day + 1));
    if (mounted) setState(() => _data = data);
  }

  @override
  Widget build(BuildContext context) => _Card(
        title: 'Écoutes',
        icon: AppIcons.chart,
        onTap: () => context.nav.push(const StatsPage()),
        child: _data == null
            ? const SizedBox.shrink()
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(
                  child: _Shrink(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const SizedBox(height: 7),
                      Text(span(_data!.time), style: Da.section.copyWith(fontSize: 24, height: 1.2)),
                      const SizedBox(height: 2),
                      Text('en 7 jours', style: Da.text.copyWith(color: Da.w76)),
                    ]),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(child: Padding(padding: const EdgeInsets.only(top: 6, bottom: 3), child: IgnorePointer(child: DayBars(_data!.perDay, labels: false)))),
              ]),
      );
}

/// Morceau en cours, avec sa ligne de paroles.
class _Playing extends StatelessWidget {
  const _Playing();

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([context.player, context.library]), builder: _card);

  Widget _card(BuildContext context, Widget? _) {
    final player = context.player, t = player.current;
    if (t == null) {
      final all = context.library.tracks;
      return _Card(
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const AppIcon(AppIcons.note, size: 48),
              const SizedBox(height: 14),
              WordButton('Tout mélanger', kind: ButtonKind.main, grow: false, icon: AppIcons.play, onTap: () => player.playAll(all, origin: 'Tous les titres', shuffled: true)),
            ]),
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Stack(fit: StackFit.expand, children: [
        if (t.cover != null) CoverImage(t.cover!, width: 420) else const ColoredBox(color: Da.panel),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xb8000000), Color(0x8f000000), Color(0x4d000000), Color(0xb8000000)],
              stops: [0, .36, .62, 1],
            ),
          ),
        ),
        CustomPaint(foregroundPainter: const Rim(28), child: const SizedBox.expand()),
        Tap(onTap: () => context.nav.player.value = true, label: 'Ouvrir le lecteur', radius: 28, builder: (_, _) => const SizedBox.expand()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            IgnorePointer(
              child: Row(children: [
                Expanded(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.bold)),
                const SizedBox(width: 12),
                Flexible(child: Text(t.by, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text)),
              ]),
            ),
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: LyricsView(track: t, center: .4, quiet: true))),
            Row(children: [
              RoundButton(AppIcons.previous, label: 'Morceau précédent', onTap: player.previous),
              const SizedBox(width: 8),
              RoundButton(player.playing ? AppIcons.pause : AppIcons.play, label: player.playing ? 'Pause' : 'Jouer', onTap: player.toggle),
              const SizedBox(width: 8),
              RoundButton(AppIcons.next, label: 'Morceau suivant', onTap: player.queue.manualNext == null ? null : player.next),
              const SizedBox(width: 12),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: player.position,
                  builder: (_, at, _) {
                    final total = player.duration, ms = total.inMilliseconds;
                    return Row(children: [
                      Expanded(
                        child: SeekBar(value: ms == 0 ? 0 : at.inMilliseconds / ms, label: 'Avancée', slim: true, format: (v) => clock(total * v), onChanged: ms == 0 ? null : (v) => player.seek(total * v)),
                      ),
                      const SizedBox(width: 10),
                      Text(clock(at), style: Da.text.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    ]);
                  },
                ),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

class _UpNext extends StatelessWidget {
  const _UpNext();

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([context.player, context.library]), builder: _card);

  Widget _card(BuildContext context, Widget? _) {
    final player = context.player;
    final next = player.queue.upcoming;
    final t = next.isEmpty ? null : context.library.track(next.first.trackId);
    return _Card(
      title: 'À suivre',
      icon: AppIcons.queue,
      onTap: () => openQueue(context),
      child: t == null ? Align(alignment: Alignment.centerLeft, child: Text(player.current == null ? 'File vide' : 'Rien après ce titre', style: Da.text.copyWith(color: Da.w76))) : _TrackLine(t, more: next.length - 1),
    );
  }
}

/// Un morceau aimé mais pas écouté depuis longtemps.
class _Again extends StatelessWidget {
  const _Again(this.library);

  final Library library;

  @override
  Widget build(BuildContext context) {
    final mixes = dailyMixes(library);
    final mix = mixes.where((m) => m.id == 'oublies').firstOrNull ?? mixes.firstOrNull;
    if (mix == null) {
      final t = library.tracks.firstOrNull;
      return _Card(title: 'Dernier ajout', icon: AppIcons.plus, onTap: t == null ? null : () => context.player.playAll([t], index: 0, origin: t.title), child: t == null ? const SizedBox.shrink() : _TrackLine(t));
    }
    return _Card(
      title: mix.title,
      icon: AppIcons.mix,
      onTap: () => unawaited(context.player.playAll(mix.tracks, index: 0, origin: mix.title, shuffled: false)),
      child: _TrackLine(mix.tracks.first, more: mix.tracks.length - 1),
    );
  }
}

class _TrackLine extends StatelessWidget {
  const _TrackLine(this.track, {this.more = 0});

  final Track track;
  final int more;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = (box.maxHeight - 8).clamp(28.0, 60.0);
        return Row(children: [
          Cover(track.cover, size: size, radius: size * .225),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.section.copyWith(height: 1.35)),
              if (box.maxHeight > 46) Text('${track.by} · ${clock(track.duration)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.w76)),
            ]),
          ),
          if (more > 0) Text('+ ${number(more)}', style: Da.text.copyWith(color: Da.w76)),
        ]);
      });
}
