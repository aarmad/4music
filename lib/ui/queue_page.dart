/// File d'attente : le morceau en cours, ceux qui suivent et ceux d'avant.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'track_list.dart';

class QueuePage extends StatelessWidget {
  const QueuePage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.player,
        builder: (context, _) {
          final player = context.player, now = player.current;
          final next = [for (final i in player.queue.upcoming) if (context.library.track(i.trackId) case final t?) (i, t)];
          final asked = next.where((e) => !e.$1.suggested).length;
          final left = next.fold(Duration.zero, (d, e) => d + e.$2.duration);
          return Frame(
            title: "File d'attente",
            actions: [
              if (next.isNotEmpty) SizedBox(width: 84, child: WordButton('Vider', height: 42, onTap: () => _clear(context))),
            ],
            bottom: now == null
                ? null
                : Row(children: [
                    Expanded(child: WordButton('Mélanger', onTap: next.length < 2 ? null : player.shuffleUpcoming)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: WordButton('Garder en playlist', onTap: () {
                        final ids = {now.id, for (final e in next) e.$2.id}.toList();
                        unawaited(createPlaylist(context, ids, player.queue.origin ?? ''));
                      }),
                    ),
                  ]),
            child: now == null
                ? const EmptyState(icon: AppIcons.queue, text: 'La file est vide')
                : SoftEdges(child: CustomScrollView(slivers: [
                    SliverToBoxAdapter(child: _Now(now)),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 26, 8, 12),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                          Expanded(child: Text('À suivre', style: Da.section)),
                          Text(next.isEmpty ? '' : '${count(next.length, 'titre')} · ${span(left)}', style: Da.text.copyWith(color: Da.w86)),
                        ]),
                      ),
                    ),
                    if (next.isEmpty)
                      SliverToBoxAdapter(child: Surface(padding: const EdgeInsets.fromLTRB(18, 16, 18, 16), child: Text('Rien après ce titre', style: Da.text)))
                    else
                      DecoratedSliver(
                        decoration: listDecoration,
                        sliver: SliverPadding(
                          padding: const EdgeInsets.all(8),
                          sliver: SliverReorderableList(
                            itemExtent: TrackRow.height,
                            itemCount: next.length,
                            onReorderItem: player.moveUpcoming,
                            proxyDecorator: (child, _, _) => Material(
                              type: MaterialType.transparency,
                              child: DefaultTextStyle(
                                style: Da.text,
                                child: DecoratedBox(decoration: BoxDecoration(color: const Color(0xff2f3b44), borderRadius: BorderRadius.circular(14)), child: child),
                              ),
                            ),
                            itemBuilder: (context, i) {
                              final (item, t) = next[i];
                              return Dismissible(
                                key: ValueKey(item.key),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(right: 18),
                                  decoration: BoxDecoration(color: Da.w14, borderRadius: BorderRadius.circular(14)),
                                  child: const AppIcon(AppIcons.minus),
                                ),
                                onDismissed: (_) => player.removeFromQueue(item.key),
                                child: TrackRow(
                                  t,
                                  subtitle: item.suggested && i == asked ? '${t.by} · proposé' : t.by,
                                  onTap: () => player.jump(item.key),
                                  onMenu: (at) => showTrackMenu(context, [t], at: at, queued: true, extra: MenuItem(AppIcons.minus, "Retirer d'ici", () => player.removeFromQueue(item.key))),
                                  trailing: ReorderableDragStartListener(
                                    index: i,
                                    child: Semantics(
                                      label: 'Déplacer ${t.title}',
                                      child: const MouseRegion(cursor: SystemMouseCursors.grab, child: SizedBox.square(dimension: 42, child: Center(child: AppIcon(AppIcons.handle, size: 19)))),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 14)),
                  ])),
          );
        },
      );

  Future<void> _clear(BuildContext context) async {
    final player = context.player;
    final gone = [for (final i in player.queue.upcoming) if (!i.suggested) i.trackId];
    player.clearUpcoming();
    if (gone.isEmpty) return;
    Toast.show(context, 'File vidée', action: 'Annuler', onAction: () => player.playNext(player.library.pick(gone)));
  }
}

class _Now extends StatelessWidget {
  const _Now(this.track);

  final Track track;

  @override
  Widget build(BuildContext context) {
    final player = context.player;
    return Surface(
      radius: 34,
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        Cover(track.cover, size: 88, label: 'Pochette de ${track.title}'),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.section),
            Text([track.by, ?track.album].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.w76)),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 8,
                child: ColoredBox(
                  color: Da.w20,
                  child: ValueListenableBuilder(
                    valueListenable: player.position,
                    builder: (_, at, _) {
                      final ms = player.duration.inMilliseconds;
                      return FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: ms == 0 ? 0 : (at.inMilliseconds / ms).clamp(0.0, 1.0),
                        child: const DecoratedBox(decoration: BoxDecoration(color: Da.accent, borderRadius: BorderRadius.all(Radius.circular(4)))),
                      );
                    },
                  ),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(width: 14),
        MainRound(playing: player.playing, onTap: player.toggle),
      ]),
    );
  }
}

/// Bouton rond principal « Jouer ».
class MainRound extends StatelessWidget {
  const MainRound({super.key, required this.playing, required this.onTap, this.size = 50});

  final bool playing;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        tooltip: playing ? 'Pause' : 'Jouer',
        radius: size / 2,
        builder: (_, lit) => Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          foregroundDecoration: BoxDecoration(shape: BoxShape.circle, color: lit ? const Color(0x1f000000) : const Color(0x00000000)),
          decoration: const BoxDecoration(shape: BoxShape.circle, gradient: Da.go),
          child: AppIcon(playing ? AppIcons.pause : AppIcons.play, onGradient: true),
        ),
      );
}
