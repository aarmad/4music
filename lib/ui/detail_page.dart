/// Page d'un album, d'un artiste, d'une playlist, d'un mix ou d'une liste
/// automatique.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../data/mixes.dart';
import 'actions.dart';
import 'art.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'track_list.dart';

enum SmartList {
  favorites('Favoris', AppIcons.heartFull),
  recent('Écoutés récemment', AppIcons.clock),
  mostPlayed('Plus écoutés', AppIcons.chart),
  added('Derniers ajouts', AppIcons.plus),
  toCheck('À vérifier', AppIcons.alert);

  const SmartList(this.title, this.icon);

  final String title;
  final AppIcons icon;

  List<Track> of(Library l) => switch (this) {
        favorites => l.favorites,
        recent => l.recent.take(200).toList(),
        mostPlayed => l.mostPlayed.take(200).toList(),
        added => l.tracks.take(200).toList(),
        toCheck => l.tracks.where((t) => t.toCheck || t.lyrics == LyricsState.draft).toList(),
      };
}

/// Contenu d'une page, relu dans la bibliothèque à chaque changement.
class _Content {
  const _Content(this.title, this.subtitle, this.tracks, {this.covers = const [], this.albums = const [], this.numbers = false, this.plays = false, this.by, this.playlist});

  final String title, subtitle;
  final List<Track> tracks;
  final List<String> covers;
  final List<Album> albums;
  final bool numbers, plays;

  /// Artiste de l'album, qu'on peut ouvrir.
  final String? by;
  final PlaylistView? playlist;
}

class DetailPage extends StatefulWidget {
  const DetailPage._(this._read);

  DetailPage.album(String key)
      : this._((l) {
          final a = l.album(key);
          if (a == null) return null;
          return _Content(a.title, [if (a.year != null) '${a.year}', count(a.tracks.length, 'titre'), span(a.duration)].join(' · '), a.tracks,
              covers: [?a.cover], numbers: a.tracks.any((t) => t.trackNo != null), by: a.artist);
        });

  DetailPage.artist(String name)
      : this._((l) {
          final a = l.artist(name);
          if (a == null) return null;
          final key = fold(a.name);
          final own = [for (final x in l.albums) if (fold(x.artist) == key) x]..sort((x, y) => (y.year ?? 0).compareTo(x.year ?? 0));
          // Les albums des autres où il apparaît viennent après les siens.
          final also = {for (final t in a.tracks) ?l.albumOf(t)}..removeAll(own);
          return _Content(a.name, [count(a.tracks.length, 'titre'), if (own.isNotEmpty) count(own.length, 'album')].join(' · '), a.tracks, covers: [?a.cover], albums: [...own, ...also]);
        });

  DetailPage.playlist(String id)
      : this._((l) {
          final p = l.playlist(id);
          if (p == null) return null;
          return _Content(p.name, p.tracks.isEmpty ? 'Vide' : '${count(p.tracks.length, 'titre')} · ${span(p.duration)}', p.tracks, covers: p.covers, playlist: p);
        });

  DetailPage.mix(Mix mix)
      : this._((l) {
          final tracks = l.pick(mix.tracks.map((t) => t.id));
          return _Content(mix.title, '${count(tracks.length, 'titre')} · ${span(tracks.fold(Duration.zero, (d, t) => d + t.duration))}', tracks, covers: mix.covers);
        });

  DetailPage.smart(SmartList list)
      : this._((l) {
          final tracks = list.of(l);
          return _Content(list.title, tracks.isEmpty ? 'Vide' : '${count(tracks.length, 'titre')} · ${span(tracks.fold(Duration.zero, (d, t) => d + t.duration))}', tracks,
              covers: {for (final t in tracks) ?t.cover}.take(4).toList(), plays: list == mostPlayed);
        });

  static const mostPlayed = SmartList.mostPlayed;

  final _Content? Function(Library) _read;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  final Picks _picks = Picks();
  final ScrollController _scroll = ScrollController();
  bool _sorting = false;

  @override
  void dispose() {
    _picks.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.library,
        builder: (context, _) {
          final c = widget._read(context.library);
          if (c == null) {
            // Album vidé ou playlist supprimée pendant qu'on la regardait.
            return Column(children: [
              Padding(padding: EdgeInsets.fromLTRB(14, MediaQuery.paddingOf(context).top + 14, 14, 0), child: Row(children: [RoundButton(AppIcons.back, label: 'Retour', onTap: () => Navigator.maybePop(context))])),
              const Expanded(child: EmptyState(icon: AppIcons.disc, text: "Il n'y a plus rien ici")),
            ]);
          }
          return PopScope(
            canPop: !_picks.on && !_sorting,
            onPopInvokedWithResult: (did, _) {
              if (did) return;
              _picks.clear();
              setState(() => _sorting = false);
            },
            child: _body(context, c),
          );
        },
      );

  Widget _body(BuildContext context, _Content c) {
    final top = MediaQuery.paddingOf(context).top, wide = Da.isWide(context);
    final edge = wide ? 24.0 : 14.0;
    return LayoutBuilder(builder: (context, box) {
      final art = wide ? 300.0 : math.min(box.maxWidth, box.maxHeight * .46);
      final playlist = c.playlist;
      return Stack(children: [
        SoftEdges(child: Scrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverToBoxAdapter(child: _head(context, c, art, edge, wide)),
            if (c.albums.isNotEmpty) ...[
              SliverToBoxAdapter(child: _Heading('Albums', edge: edge)),
              SliverToBoxAdapter(child: AlbumRow(c.albums, edge: edge)),
              SliverToBoxAdapter(child: _Heading('Titres', edge: edge)),
            ],
            if (c.tracks.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(top: 40),
                sliver: SliverToBoxAdapter(
                  child: EmptyState(
                    icon: AppIcons.note,
                    text: 'Rien ici pour le moment',
                    action: playlist == null ? null : 'Choisir des titres',
                    onAction: () => context.nav.go(1),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(edge, 0, edge, 14),
                sliver: _sorting && playlist != null
                    ? _SortSliver(playlist)
                    : TrackSliver(
                        tracks: c.tracks,
                        picks: _picks,
                        origin: c.title,
                        numbers: c.numbers,
                        plays: c.plays,
                        showAlbum: wide && c.by == null,
                        subtitle: c.by == null ? null : (t) => t.by,
                        extra: playlist == null ? null : (i) => MenuItem(AppIcons.minus, "Retirer d'ici", () => _remove(context, playlist, [playlist.entries[i]])),
                      ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 72)),
          ]),
        )),
        Positioned(
          top: top + 14,
          left: edge,
          right: edge,
          child: Row(children: [
            RoundButton(AppIcons.back, label: 'Retour', onTap: () => Navigator.maybePop(context)),
            const Spacer(),
            if (_sorting)
              SizedBox(width: 120, child: WordButton('Terminé', height: 42, kind: ButtonKind.main, onTap: () => setState(() => _sorting = false)))
            else
              Builder(
                builder: (context) => RoundButton(AppIcons.more, label: 'Plus', onTap: () => _menu(context, c)),
              ),
          ]),
        ),
        Positioned(
          left: edge,
          right: edge,
          bottom: 0,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: PicksBar(
                _picks,
                tracks: c.tracks,
                onRemove: playlist == null
                    ? null
                    : (list) {
                        final ids = {for (final t in list) t.id};
                        _remove(context, playlist, [for (final e in playlist.entries) if (ids.contains(e.trackId)) e]);
                      },
              ),
            ),
          ),
        ),
      ]);
    });
  }

  Widget _head(BuildContext context, _Content c, double art, double edge, bool wide) {
    final texts = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Semantics(header: true, child: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: wide ? Da.title.copyWith(fontSize: 34) : Da.title)),
      const SizedBox(height: 5),
      if (c.by != null)
        Tap(
          onTap: () => context.nav.push(DetailPage.artist(c.by!)),
          radius: 8,
          builder: (_, lit) => Text(c.by!, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.bold.copyWith(shadows: Da.shadow, color: lit ? Da.accent : null)),
        ),
      Text(c.subtitle, style: Da.text.copyWith(color: Da.w86, shadows: Da.shadow)),
    ]);
    if (wide) {
      return Padding(
        // La pochette tient entre le bouton de retour et le menu.
        padding: EdgeInsets.fromLTRB(edge + 60, 14, edge + 60, 22),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Mosaic(c.covers, size: 196),
          const SizedBox(width: 24),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [texts, const SizedBox(height: 18), PlayButtons(c.tracks, origin: c.title, maxWidth: 340)])),
        ]),
      );
    }
    return Stack(children: [
      SizedBox(height: art, width: double.infinity, child: c.covers.length >= 4 && c.by == null ? _FadedMosaic(c.covers, art) : Art(c.covers.firstOrNull, shape: ArtShape.top)),
      Padding(
        padding: EdgeInsets.fromLTRB(edge, math.max(art - 92, 120), edge, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: texts),
          const SizedBox(height: 18),
          PlayButtons(c.tracks, origin: c.title, maxWidth: double.infinity),
        ]),
      ),
    ]);
  }

  void _menu(BuildContext context, _Content c) {
    final at = menuSpot(context);
    final p = c.playlist;
    unawaited(showActions(context, at: at, [
      MenuItem(AppIcons.play, 'Jouer ensuite', () => queueUp(context, c.tracks, next: true)),
      MenuItem(AppIcons.queue, 'À la suite', () => queueUp(context, c.tracks)),
      if (p == null) ...[
        MenuItem(AppIcons.addTo, 'Dans une playlist', () => addToPlaylist(context, c.tracks)),
        MenuItem(AppIcons.plus, 'Garder en playlist', () => createPlaylist(context, [for (final t in c.tracks) t.id], c.title)),
      ] else ...[
        if (p.tracks.length > 1) MenuItem(AppIcons.handle, "Changer l'ordre", () => setState(() => _sorting = true)),
        MenuItem(AppIcons.edit, 'Renommer', () async {
          final library = context.library;
          final name = await askName(context, title: 'Renommer', yes: 'Renommer', initial: p.name);
          if (name != null) await library.renamePlaylist(p.id, name);
        }),
        MenuItem(AppIcons.trash, 'Supprimer la playlist', danger: true, () async {
          final library = context.library, nav = Navigator.of(this.context);
          final ok = await confirm(context, title: 'Supprimer « ${p.name} » ?', text: 'Les morceaux restent dans ta bibliothèque.', yes: 'Supprimer');
          if (!ok) return;
          nav.pop();
          await library.removePlaylist(p.id);
          if (nav.mounted) Toast.show(nav.context, 'Playlist supprimée', action: 'Annuler', onAction: () => library.restorePlaylist(p.id));
        }),
      ],
    ]));
  }

  void _remove(BuildContext context, PlaylistView p, List<PlaylistEntry> entries) {
    final library = context.library;
    unawaited(library.removeFromPlaylist(p.id, [for (final e in entries) e.id]));
    Toast.show(context, entries.length == 1 ? 'Retiré de ${p.name}' : '${count(entries.length, 'titre')} retirés', action: 'Annuler', onAction: () => library.restoreEntries(p.id, entries));
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {required this.edge});

  final String text;
  final double edge;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(edge + 8, 14, edge + 8, 12),
        child: Semantics(header: true, child: Text(text, style: Da.section)),
      );
}

/// Quatre pochettes en fond, fondues vers le bas.
class _FadedMosaic extends StatelessWidget {
  const _FadedMosaic(this.covers, this.size);

  final List<String> covers;
  final double size;

  @override
  Widget build(BuildContext context) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xff000000), Color(0x6b000000), Color(0x00000000)],
          stops: [.42, .66, .84],
        ).createShader(r),
        child: GridView.count(
          crossAxisCount: 2,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: MediaQuery.sizeOf(context).width / size,
          children: [for (final c in covers.take(4)) CoverImage(c, width: MediaQuery.sizeOf(context).width / 2)],
        ),
      );
}

/// Rangée d'albums qui défile de côté.
class AlbumRow extends StatelessWidget {
  const AlbumRow(this.albums, {super.key, this.edge = 14, this.size = 132});

  final List<Album> albums;
  final double edge, size;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: size + 4 + GroupTile.below(context),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: edge),
          itemCount: albums.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (context, i) => SizedBox(width: size, child: AlbumTile(albums[i], size: size)),
        ),
      );
}

class AlbumTile extends StatelessWidget {
  const AlbumTile(this.album, {super.key, required this.size, this.showArtist = false});

  final Album album;
  final double size;
  final bool showArtist;

  @override
  Widget build(BuildContext context) => GroupTile(
        name: album.title,
        detail: showArtist ? album.artist : [if (album.year != null) '${album.year}', count(album.tracks.length, 'titre')].join(' · '),
        image: Cover(album.cover, size: size, icon: AppIcons.disc),
        onTap: () => context.nav.push(DetailPage.album(album.key)),
        onMenu: (at) => showGroupMenu(context, album.title, album.tracks, at: at),
        size: size,
      );
}

/// Tuile d'une grille : image, nom et détail.
class GroupTile extends StatelessWidget {
  const GroupTile({super.key, required this.name, required this.detail, required this.image, required this.onTap, this.onMenu, required this.size});

  final String name, detail;
  final Widget image;
  final VoidCallback onTap;
  final void Function(Offset? at)? onMenu;
  final double size;

  /// Hauteur du nom et du détail sous l'image, selon la taille des textes.
  static double below(BuildContext context) => 10.8 + 2.8 * MediaQuery.textScalerOf(context).scale(Da.text.fontSize!);

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        onLongPress: onMenu == null ? null : () => onMenu!(null),
        onMenu: onMenu,
        label: '$name, $detail',
        radius: size * .225,
        builder: (context, lit) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AnimatedScale(scale: lit ? 1.03 : 1, duration: Da.fast, curve: Da.curve, child: image),
          const SizedBox(height: 8),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.bold.copyWith(height: 1.4))),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.w86, height: 1.4))),
        ]),
      );
}

/// Playlist en cours de rangement : on tire les lignes par leur poignée.
class _SortSliver extends StatelessWidget {
  const _SortSliver(this.list);

  final PlaylistView list;

  @override
  Widget build(BuildContext context) => DecoratedSliver(
        decoration: listDecoration,
        sliver: SliverPadding(
          padding: const EdgeInsets.all(8),
          sliver: SliverReorderableList(
            itemExtent: TrackRow.height,
            itemCount: list.tracks.length,
            onReorderItem: (from, to) => context.library.moveInPlaylist(list.id, from, to),
            proxyDecorator: (child, _, _) => Material(
              type: MaterialType.transparency,
              child: DefaultTextStyle(
                style: Da.text,
                child: DecoratedBox(decoration: BoxDecoration(color: const Color(0xff2f3b44), borderRadius: BorderRadius.circular(14)), child: child),
              ),
            ),
            itemBuilder: (context, i) => TrackRow(
              list.tracks[i],
              key: ValueKey(list.entries[i].id),
              onTap: () {},
              trailing: ReorderableDragStartListener(
                index: i,
                child: const MouseRegion(cursor: SystemMouseCursors.grab, child: SizedBox.square(dimension: 42, child: Center(child: AppIcon(AppIcons.handle, size: 19)))),
              ),
            ),
          ),
        ),
      );
}
