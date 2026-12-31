/// Listes de morceaux, avec choix de plusieurs à la fois.
library;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'parts.dart';

/// Morceaux choisis.
class Picks extends ChangeNotifier {
  final Set<String> _ids = {};

  bool get on => _ids.isNotEmpty;
  int get length => _ids.length;
  bool has(String id) => _ids.contains(id);

  void toggle(String id) {
    if (!_ids.remove(id)) _ids.add(id);
    notifyListeners();
  }

  void addAll(Iterable<String> ids) {
    _ids.addAll(ids);
    notifyListeners();
  }

  void clear() {
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
  }

  /// Les morceaux choisis, dans l'ordre de [list].
  List<Track> of(List<Track> list) => [for (final t in list) if (_ids.contains(t.id)) t];
}

/// Fond commun aux listes : un panneau arrondi.
const listDecoration = BoxDecoration(
  color: Color(0xb81b252d),
  borderRadius: BorderRadius.all(Radius.circular(28)),
  border: Border.fromBorderSide(BorderSide(color: Da.w13)),
);

/// Morceaux d'une page qui défile.
class TrackSliver extends StatelessWidget {
  const TrackSliver({
    super.key,
    required this.tracks,
    required this.picks,
    required this.origin,
    this.numbers = false,
    this.subtitle,
    this.plays = false,
    this.showAlbum = false,
    this.extra,
    this.card = true,
  });

  final List<Track> tracks;
  final Picks picks;

  /// Nom donné à la lecture : « Rivages », « Favoris »…
  final String origin;
  final bool numbers, plays, showAlbum, card;
  final String Function(Track)? subtitle;

  /// Entrée de menu en plus, selon la place dans la liste.
  final MenuItem Function(int index)? extra;

  void _tap(BuildContext context, int i) {
    if (picks.on) return picks.toggle(tracks[i].id);
    final player = context.player;
    if (player.current?.id == tracks[i].id && player.queue.origin == origin) {
      player.toggle();
    } else {
      player.playAll(tracks, index: i, origin: origin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = SliverFixedExtentList.builder(
      itemExtent: TrackRow.height,
      itemCount: tracks.length,
      findChildIndexCallback: (key) {
        final i = key is ValueKey<(String, int)> ? key.value.$2 : -1;
        return i >= 0 && i < tracks.length && tracks[i].id == (key as ValueKey<(String, int)>).value.$1 ? i : null;
      },
      itemBuilder: (context, i) => ListenableBuilder(
        key: ValueKey((tracks[i].id, i)),
        listenable: picks,
        builder: (context, _) => TrackRow(
          tracks[i],
          place: numbers ? tracks[i].trackNo ?? i + 1 : null,
          subtitle: subtitle?.call(tracks[i]),
          count: plays ? tracks[i].plays : null,
          showAlbum: showAlbum,
          picking: picks.on,
          picked: picks.has(tracks[i].id),
          onTap: () => _tap(context, i),
          onLongPress: () => picks.toggle(tracks[i].id),
          onMenu: (at) => picks.has(tracks[i].id) && picks.length > 1
              ? showTrackMenu(context, picks.of(tracks), at: at)
              : showTrackMenu(context, [tracks[i]], at: at, onSelect: () => picks.toggle(tracks[i].id), extra: extra?.call(i)),
        ),
      ),
    );
    if (!card) return list;
    return DecoratedSliver(decoration: listDecoration, sliver: SliverPadding(padding: const EdgeInsets.all(8), sliver: list));
  }
}

/// Barre d'actions des morceaux choisis.
class PicksBar extends StatelessWidget {
  const PicksBar(this.picks, {super.key, required this.tracks, this.onRemove});

  final Picks picks;

  /// Liste affichée, pour garder l'ordre.
  final List<Track> tracks;

  /// Retire de la playlist ouverte.
  final void Function(List<Track>)? onRemove;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: picks,
        builder: (context, _) {
          void run(void Function(List<Track> list) job) {
            final list = picks.of(tracks);
            picks.clear();
            job(list);
          }

          return AnimatedSwitcher(
            duration: Da.fast,
            transitionBuilder: (child, t) => FadeTransition(opacity: t, child: SlideTransition(position: Tween(begin: const Offset(0, .4), end: Offset.zero).animate(t), child: child)),
            child: !picks.on
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SizedBox(
                      height: 60,
                      child: Glass(
                        radius: 28,
                        opacity: .92,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(children: [
                            PlainButton(AppIcons.close, label: 'Terminer', iconSize: 19, onTap: picks.clear),
                            Expanded(child: Text(number(picks.length), style: Da.section)),
                            if (picks.length < tracks.length) PlainButton(AppIcons.check, label: 'Tout choisir', onTap: () => picks.addAll(tracks.map((t) => t.id))),
                            PlainButton(AppIcons.queue, label: 'À la suite', onTap: () => run((l) => queueUp(context, l))),
                            PlainButton(AppIcons.addTo, label: 'Dans une playlist', onTap: () => run((l) => addToPlaylist(context, l))),
                            PlainButton(AppIcons.heart, label: 'En favori', onTap: () => run((l) => toggleFavorite(context, l))),
                            if (onRemove != null)
                              PlainButton(AppIcons.minus, label: "Retirer d'ici", onTap: () => run(onRemove!))
                            else
                              PlainButton(AppIcons.trash, label: 'Supprimer', onTap: () => run((l) => discardTracks(context, l))),
                          ]),
                        ),
                      ),
                    ),
                  ),
          );
        },
      );
}

/// Boutons « Jouer » et « Aléatoire » d'une page.
class PlayButtons extends StatelessWidget {
  const PlayButtons(this.tracks, {super.key, required this.origin, this.maxWidth = 420});

  final List<Track> tracks;
  final String origin;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: ListenableBuilder(
          listenable: context.player,
          builder: (context, _) {
            final player = context.player;
            final here = player.queue.origin == origin && player.current != null;
            return Row(children: [
              Expanded(
                child: WordButton(
                  here && player.playing ? 'Pause' : 'Jouer',
                  kind: ButtonKind.main,
                  icon: here && player.playing ? AppIcons.pause : AppIcons.play,
                  onTap: tracks.isEmpty ? null : () => here ? player.toggle() : player.playAll(tracks, index: 0, origin: origin, shuffled: false),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: WordButton('Aléatoire', onTap: tracks.isEmpty ? null : () => player.playAll(tracks, origin: origin, shuffled: true))),
            ]);
          },
        ),
      );
}
