/// Grand lecteur du téléphone, et ses morceaux réutilisés sur grand écran.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../player/play_queue.dart';
import 'actions.dart';
import 'art.dart';
import 'basics.dart';
import 'da.dart';
import 'detail_page.dart';
import 'icons.dart';
import 'lyrics_view.dart';
import 'nav.dart';
import 'parts.dart';
import 'track_page.dart';

/// Page entière du téléphone. [onClose] la fait redescendre.
class PlayerPage extends StatelessWidget {
  const PlayerPage({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([context.player, context.library, context.prefs]),
        builder: (context, _) {
          final player = context.player, t = player.current;
          if (t == null) return const SizedBox.expand();
          final words = context.prefs.flag('paroles_en_grand');
          final safe = MediaQuery.paddingOf(context);
          return LayoutBuilder(builder: (context, box) {
            final side = math.min(box.maxWidth, box.maxHeight * .52);
            // Place de la pochette, une fois la barre du haut retirée.
            final gap = words ? 0.0 : math.max(24.0, side * .78 - safe.top - 14 - 42 - 36);
            return Stack(children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: side,
                child: AnimatedOpacity(
                  opacity: words ? 0 : 1,
                  duration: const Duration(milliseconds: 500),
                  child: Art(t.cover, shape: ArtShape.top, label: 'Pochette de ${t.title}'),
                ),
              ),
              if (t.cover == null && !words) Positioned(top: 0, left: 0, right: 0, height: side * .8, child: const Center(child: AppIcon(AppIcons.note, size: 96, color: Da.w20, plain: true))),
              Padding(
                padding: EdgeInsets.fromLTRB(14, safe.top + 14, 14, safe.bottom + 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    RoundButton(AppIcons.down, label: 'Réduire', onTap: onClose),
                    Expanded(child: _Origin(player.queue.origin)),
                    PlayerButtons(t),
                  ]),
                  AnimatedSize(duration: Da.slide, curve: Da.curve, child: SizedBox(height: gap + 18)),
                  PlayerTitle(t, big: true),
                  const SizedBox(height: 18),
                  Expanded(child: LyricsView(track: t, center: words ? .32 : .42)),
                  const SizedBox(height: 18),
                  const TimeBar(),
                  const SizedBox(height: 14),
                  const TransportRow(),
                  const SizedBox(height: 18),
                  Row(children: [
                    Expanded(child: Choice('Aléatoire', grow: true, on: player.queue.shuffle, onTap: player.toggleShuffle)),
                    const SizedBox(width: 8),
                    Expanded(child: RepeatChoice(player.queue.repeat)),
                    const SizedBox(width: 8),
                    Expanded(child: Choice('Paroles', grow: true, on: words, onTap: () => context.prefs.setFlag('paroles_en_grand', !words))),
                  ]),
                ]),
              ),
            ]);
          });
        },
      );
}

class RepeatChoice extends StatelessWidget {
  const RepeatChoice(this.mode, {super.key});

  final Repeat mode;

  @override
  Widget build(BuildContext context) => Choice(
        mode == Repeat.one ? 'Ce titre' : 'Répéter',
        grow: true,
        on: mode != Repeat.off,
        icon: mode == Repeat.one ? AppIcons.repeatOne : null,
        onTap: context.player.cycleRepeat,
      );
}

class _Origin extends StatelessWidget {
  const _Origin(this.name);

  final String? name;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: Da.text.copyWith(color: Da.w86, shadows: Da.shadow)),
      );
}

/// Favori, file d'attente et suite des actions.
class PlayerButtons extends StatelessWidget {
  const PlayerButtons(this.track, {super.key, this.edit = false});

  final Track track;
  final bool edit;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        RoundButton(
          track.isFavorite ? AppIcons.heartFull : AppIcons.heart,
          label: track.isFavorite ? 'Retirer des favoris' : 'En favori',
          color: track.isFavorite ? Da.accent : null,
          selected: track.isFavorite,
          onTap: () => toggleFavorite(context, [track]),
        ),
        if (edit) ...[const SizedBox(width: 8), RoundButton(AppIcons.edit, label: 'Infos et paroles', onTap: () => openSheet<void>(context, TrackPage(track.id)))],
        const SizedBox(width: 8),
        RoundButton(AppIcons.queue, label: "File d'attente", onTap: () => openQueue(context)),
        const SizedBox(width: 8),
        Builder(builder: (context) => RoundButton(AppIcons.more, label: 'Plus', badge: context.player.sleeping, onTap: () => _more(context))),
      ]);

  void _more(BuildContext context) {
    final album = context.library.albumOf(track), player = context.player;
    unawaited(showActions(context, at: menuSpot(context), [
      MenuItem(AppIcons.moon, player.sleeping ? 'Minuteur en marche' : 'Minuteur', () => showSleep(context), on: player.sleeping),
      MenuItem(AppIcons.edit, 'Infos et paroles', () => openSheet<void>(context, TrackPage(track.id))),
      MenuItem(AppIcons.addTo, 'Dans une playlist', () => addToPlaylist(context, [track])),
      if (album != null) MenuItem(AppIcons.disc, "Voir l'album", () => context.nav.push(DetailPage.album(album.key))),
      if (track.artist != null) MenuItem(AppIcons.artist, "Voir l'artiste", () => openArtist(context, track)),
      MenuItem(AppIcons.mix, 'Titres proches', () => playSimilar(context, track)),
      MenuItem(AppIcons.trash, 'Supprimer', () => discardTracks(context, [track]), danger: true),
    ]));
  }
}

/// Arrête la musique plus tard.
Future<void> showSleep(BuildContext context) => showPanel<void>(context, width: 420, builder: (context) {
      final player = context.player;
      return ListenableBuilder(
        listenable: player,
        builder: (context, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const PanelHead('Minuteur'),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (player.sleeping) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
                  child: _SleepLeft(player.sleepAt, atEnd: player.sleepAtEnd),
                ),
              ],
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in const [10, 15, 30, 45, 60, 90])
                  Choice(m < 60 ? '$m min' : (m == 60 ? '1 h' : '1 h 30'), on: false, height: 42, onTap: () {
                    player.sleepIn(Duration(minutes: m));
                    Navigator.pop(context);
                    Toast.show(context, 'Arrêt dans ${span(Duration(minutes: m))}');
                  }),
                Choice('Fin du titre', on: player.sleepAtEnd, height: 42, onTap: () {
                  player.sleepAfterTrack();
                  Navigator.pop(context);
                }),
              ]),
              if (player.sleeping) ...[
                const SizedBox(height: 14),
                WordButton('Arrêter le minuteur', onTap: () {
                  player.sleepIn(null);
                  Navigator.pop(context);
                }),
              ],
            ]),
          ),
        ]),
      );
    });

class _SleepLeft extends StatelessWidget {
  const _SleepLeft(this.at, {required this.atEnd});

  final DateTime? at;
  final bool atEnd;

  @override
  Widget build(BuildContext context) {
    if (atEnd) return Text('À la fin du titre', style: Da.title);
    return StreamBuilder(
      stream: Stream<void>.periodic(const Duration(seconds: 1)),
      builder: (_, _) => Text(clock(at!.difference(DateTime.now())), style: Da.title.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
    );
  }
}

class PlayerTitle extends StatelessWidget {
  const PlayerTitle(this.track, {super.key, this.big = false});

  final Track track;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final soft = Da.text.copyWith(color: Da.w86, shadows: Da.shadow), album = context.library.albumOf(track);
    Widget link(String text, VoidCallback? go) => go == null
        ? Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: soft)
        : Tap(onTap: go, radius: 6, builder: (_, lit) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: soft.copyWith(color: lit ? Da.accent : null)));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Da.title)),
        const SizedBox(height: 5),
        Row(children: [
          Flexible(child: link(track.by, track.artist == null ? null : () => openArtist(context, track))),
          if (track.album != null) ...[
            Text(' · ', style: soft),
            Flexible(child: link(track.album!, album == null ? null : () => context.nav.push(DetailPage.album(album.key)))),
          ],
        ]),
      ]),
    );
  }
}

/// Curseur du temps et ses deux durées.
class TimeBar extends StatefulWidget {
  const TimeBar({super.key, this.inline = false});

  /// Durées de chaque côté du curseur plutôt que dessous.
  final bool inline;

  @override
  State<TimeBar> createState() => _TimeBarState();
}

class _TimeBarState extends State<TimeBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final player = context.player;
    return ListenableBuilder(
      listenable: Listenable.merge([player, player.position]),
      builder: (context, _) {
        final at = player.position.value, total = player.duration, ms = total.inMilliseconds;
        final value = ms == 0 ? 0.0 : (at.inMilliseconds / ms).clamp(0.0, 1.0);
        final shown = _drag == null ? at : total * _drag!;
        final bar = SeekBar(
          value: value,
          label: 'Avancée',
          format: (v) => clock(total * v),
          onPreview: (v) => setState(() => _drag = v),
          onChanged: ms == 0 ? null : (v) => player.seek(total * v),
        );
        final style = Da.text.copyWith(color: Da.w86, fontFeatures: const [FontFeature.tabularFigures()]);
        if (widget.inline) {
          return Row(children: [
            SizedBox(width: 46, child: Text(clock(shown), textAlign: TextAlign.right, style: style)),
            const SizedBox(width: 12),
            Expanded(child: bar),
            const SizedBox(width: 12),
            SizedBox(width: 46, child: Text(clock(total), style: style)),
          ]);
        }
        return Column(children: [
          bar,
          const SizedBox(height: 4),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(clock(shown), style: style), Text(clock(total), style: style)]),
        ]);
      },
    );
  }
}

/// Précédent, jouer, suivant.
class TransportRow extends StatelessWidget {
  const TransportRow({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: context.player, builder: _row);

  Widget _row(BuildContext context, Widget? _) {
    final player = context.player, playing = player.playing;
    return Row(children: [
      RoundButton(AppIcons.previous, label: 'Morceau précédent', size: 50, onTap: player.previous),
      const SizedBox(width: 10),
      Expanded(child: WordButton(playing ? 'Pause' : 'Jouer', kind: ButtonKind.main, icon: playing ? AppIcons.pause : AppIcons.play, onTap: player.toggle)),
      const SizedBox(width: 10),
      RoundButton(AppIcons.next, label: 'Morceau suivant', size: 50, onTap: player.queue.manualNext == null ? null : player.next),
    ]);
  }
}

/// Petit lecteur, posé en bas de toutes les pages du téléphone.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([context.player, context.library]),
        builder: (context, _) {
          final player = context.player, t = player.current;
          if (t == null) return const SizedBox.shrink();
          return SizedBox(
            height: 60,
            child: Stack(children: [
              Positioned.fill(
                child: Glass(
                  radius: 28,
                  child: Row(children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // Un geste de côté change de morceau.
                        onHorizontalDragEnd: (d) {
                          final v = d.primaryVelocity ?? 0;
                          if (v < -300) player.next();
                          if (v > 300) player.previous();
                        },
                        child: Tap(
                          onTap: onOpen,
                          onLongPress: () => showTrackMenu(context, [t]),
                          radius: 28,
                          label: 'Ouvrir le lecteur, ${t.title}, ${t.by}',
                          builder: (_, lit) => Padding(
                            padding: const EdgeInsets.only(left: 11),
                            child: Row(children: [
                              Cover(t.cover, size: 38),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.row),
                                  Text(t.by, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.row.copyWith(color: Da.w76)),
                                ]),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                    PlainButton(player.playing ? AppIcons.pause : AppIcons.play, label: player.playing ? 'Pause' : 'Jouer', onTap: player.toggle),
                    PlainButton(AppIcons.next, label: 'Morceau suivant', onTap: player.queue.manualNext == null ? null : player.next),
                    const SizedBox(width: 9),
                  ]),
                ),
              ),
              // Avancée du morceau, en trait fin sous le texte.
              Positioned(
                left: 28,
                right: 28,
                bottom: 3,
                height: 3,
                child: ValueListenableBuilder(
                  valueListenable: player.position,
                  builder: (_, at, _) {
                    final ms = player.duration.inMilliseconds;
                    return FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: ms == 0 ? 0 : (at.inMilliseconds / ms).clamp(0.0, 1.0),
                      child: const DecoratedBox(decoration: BoxDecoration(color: Da.accent, borderRadius: BorderRadius.all(Radius.circular(2)))),
                    );
                  },
                ),
              ),
            ]),
          );
        },
      );
}
