/// Lecteur sur grand écran : panneau de droite, et version plein écran.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../data/library.dart';
import '../player/play_queue.dart';
import 'art.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'lyrics_view.dart';
import 'nav.dart';
import 'player_page.dart';
import 'queue_page.dart';

/// Panneau posé à droite des titres et des playlists.
class SidePlayer extends StatelessWidget {
  const SidePlayer({super.key});

  static const width = 372.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([context.player, context.library, context.prefs]),
        builder: (context, _) {
          final player = context.player, t = player.current;
          if (t == null) return const SizedBox.expand();
          return LayoutBuilder(builder: (context, box) {
            final art = math.min(330.0, box.maxHeight * .52);
            void open() => context.nav.player.value = true;
            return Surface(
              radius: 34,
              child: Stack(children: [
                Positioned(top: 0, left: 0, right: 0, height: art, child: Art(t.cover, shape: ArtShape.top, alignment: const Alignment(0, -.4), label: 'Pochette de ${t.title}')),
                if (t.cover == null) Positioned(top: 0, left: 0, right: 0, height: art * .84, child: const Center(child: AppIcon(AppIcons.note, size: 72, color: Da.w20, plain: true))),
                Positioned(top: 0, left: 0, right: 0, height: art * .6, child: Tap(onTap: open, label: 'Agrandir le lecteur', radius: 34, builder: (_, _) => const SizedBox.expand())),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [RoundButton(AppIcons.expand, label: 'Agrandir', onTap: open), const Spacer(), PlayerButtons(t, edit: true)]),
                    SizedBox(height: math.max(12, art * .62 - 56)),
                    PlayerTitle(t),
                    const SizedBox(height: 12),
                    Expanded(child: LyricsView(track: t, size: 19)),
                    const SizedBox(height: 12),
                    const TimeBar(),
                    const SizedBox(height: 10),
                    const TransportRow(),
                    const SizedBox(height: 12),
                    const Row(children: [ModeButtons(), SizedBox(width: 10), Expanded(child: VolumeBar())]),
                  ]),
                ),
              ]),
            );
          });
        },
      );
}

/// Aléatoire et répétition, en boutons ronds.
class ModeButtons extends StatelessWidget {
  const ModeButtons({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: context.player, builder: _row);

  Widget _row(BuildContext context, Widget? _) {
    final player = context.player, repeat = player.queue.repeat;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      RoundButton(AppIcons.shuffle, label: 'Aléatoire', on: player.queue.shuffle, onTap: player.toggleShuffle),
      const SizedBox(width: 8),
      RoundButton(
        repeat == Repeat.one ? AppIcons.repeatOne : AppIcons.repeat,
        label: switch (repeat) { Repeat.off => 'Répéter', Repeat.all => 'Toute la file se répète', Repeat.one => 'Ce titre se répète' },
        on: repeat != Repeat.off,
        onTap: player.cycleRepeat,
      ),
    ]);
  }
}

class VolumeBar extends StatelessWidget {
  const VolumeBar({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.prefs,
        builder: (context, _) {
          final player = context.player;
          return Row(children: [
            PlainButton(player.muted ? AppIcons.mute : AppIcons.volume, label: player.muted ? 'Remettre le son' : 'Couper le son', onTap: player.toggleMute),
            const SizedBox(width: 4),
            Expanded(child: SeekBar(value: player.volume, label: 'Volume', slim: true, live: true, onChanged: player.setVolume)),
          ]);
        },
      );
}

/// Lecteur sur toute la fenêtre : pochette à gauche, paroles à droite.
class FullPlayer extends StatelessWidget {
  const FullPlayer({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([context.player, context.library, context.prefs]),
        builder: (context, _) {
          final player = context.player, t = player.current;
          if (t == null) return const SizedBox.expand();
          final album = t.album, by = t.by;
          return LayoutBuilder(
            builder: (context, box) => Stack(children: [
              Positioned(top: 0, left: 0, bottom: 0, width: box.maxWidth * .62, child: Art(t.cover, shape: ArtShape.side, label: 'Pochette de ${t.title}')),
              if (t.cover == null) Positioned(top: 0, left: 0, bottom: 0, width: box.maxWidth * .46, child: const Center(child: AppIcon(AppIcons.note, size: 140, color: Da.w20, plain: true))),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    RoundButton(AppIcons.down, label: 'Réduire', onTap: onClose),
                    Expanded(child: Text(player.queue.origin ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: Da.text.copyWith(color: Da.w86, shadows: Da.shadow))),
                    PlayerButtons(t, edit: true),
                  ]),
                  const SizedBox(height: 14),
                  Expanded(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(
                        flex: 11,
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8, right: 24, bottom: 14),
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Semantics(header: true, child: Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Da.title.copyWith(fontSize: 40, height: 1.18))),
                              const SizedBox(height: 8),
                              Text(album == null ? by : '$by · $album', maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.section.copyWith(color: Da.w86, shadows: Da.shadow)),
                            ]),
                          ),
                        ),
                      ),
                      Expanded(flex: 12, child: LyricsView(track: t, size: 28, center: .4)),
                    ]),
                  ),
                  const SizedBox(height: 14),
                  Surface(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    child: Row(children: [
                      const ModeButtons(),
                      const SizedBox(width: 18),
                      RoundButton(AppIcons.previous, label: 'Morceau précédent', size: 46, onTap: player.previous),
                      const SizedBox(width: 10),
                      MainRound(playing: player.playing, onTap: player.toggle, size: 54),
                      const SizedBox(width: 10),
                      RoundButton(AppIcons.next, label: 'Morceau suivant', size: 46, onTap: player.queue.manualNext == null ? null : player.next),
                      const SizedBox(width: 10),
                      const Expanded(child: TimeBar(inline: true)),
                      const SizedBox(width: 10),
                      const SizedBox(width: 170, child: VolumeBar()),
                    ]),
                  ),
                ]),
              ),
            ]),
          );
        },
      );
}
