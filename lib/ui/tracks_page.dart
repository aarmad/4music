/// Titres, albums et artistes, avec la recherche.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'detail_page.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'track_list.dart';

enum _Kind { tracks, albums, artists }

const _sortNames = {
  TrackSort.added: 'Derniers ajouts',
  TrackSort.title: 'Titre',
  TrackSort.artist: 'Artiste',
  TrackSort.album: 'Album',
  TrackSort.duration: 'Durée',
  TrackSort.plays: 'Plus écoutés',
};

class TracksPage extends StatefulWidget {
  const TracksPage({super.key});

  @override
  State<TracksPage> createState() => _TracksPageState();
}

class _TracksPageState extends State<TracksPage> {
  final Picks _picks = Picks();
  final ScrollController _scroll = ScrollController();
  _Kind _kind = _Kind.tracks;
  Timer? _wait;
  String _asked = '';
  List<LyricHit> _lines = const [];
  late final AppNav _nav = context.nav;

  // Liste triée, gardée tant que rien ne change.
  Object? _stamp;
  List<Track> _sorted = const [];

  TrackSort get _sort => TrackSort.values.asNameMap()[context.prefs.text('tri')] ?? TrackSort.added;
  bool get _reversed => context.prefs.flag('tri_inverse');

  @override
  void initState() {
    super.initState();
    _nav.query.addListener(_typed);
    _typed();
  }

  @override
  void dispose() {
    _nav.query.removeListener(_typed);
    _wait?.cancel();
    _picks.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _typed() {
    final q = _nav.query.text.trim();
    if (q == _asked) return;
    _asked = q;
    _wait?.cancel();
    if (mounted) setState(() {});
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (q.length < 3) {
      _lines = const [];
      return;
    }
    // Les paroles sont cherchées une fois la frappe posée.
    _wait = Timer(const Duration(milliseconds: 180), () async {
      final hits = await context.library.searchLyrics(q);
      if (mounted && q == _asked) setState(() => _lines = hits);
    });
  }

  List<Track> _list(Library l) {
    final stamp = (identityHashCode(l.tracks), _sort, _reversed);
    if (stamp != _stamp) {
      _stamp = stamp;
      _sorted = l.sorted(l.tracks, _sort, reversed: _reversed);
    }
    return _sorted;
  }

  void _pickSort(BuildContext context) {
    final prefs = context.prefs, now = _sort, back = _reversed;
    showActions(context, at: menuSpot(context), [
      for (final e in _sortNames.entries)
        MenuItem(e.key == now && back ? AppIcons.restore : AppIcons.sort, e.value, on: e.key == now, () {
          // Choisir deux fois le même ordre le retourne.
          prefs.setFlag('tri_inverse', e.key == now && !back);
          prefs.set('tri', e.key.name);
          if (_scroll.hasClients) _scroll.jumpTo(0);
        }),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final wide = Da.isWide(context), edge = wide ? 24.0 : 14.0;
    return ListenableBuilder(
      listenable: Listenable.merge([context.library, context.prefs, _nav]),
      builder: (context, _) {
        final library = context.library, searching = _asked.isNotEmpty;
        final list = searching ? library.search(_asked) : _list(library);
        return PopScope(
          // Un autre onglet ouvert ne doit pas retenir le bouton Retour.
          canPop: _nav.tab != 1 || (!_picks.on && !searching),
          onPopInvokedWithResult: (did, _) {
            if (did) return;
            _picks.on ? _picks.clear() : _nav.query.clear();
          },
          child: Padding(
            padding: EdgeInsets.fromLTRB(edge, 12, edge, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              InputField(controller: _nav.query, focus: _nav.queryFocus, icon: AppIcons.search, hint: 'Titre, artiste, paroles', label: 'Chercher', clearable: true),
              const SizedBox(height: 12),
              if (!searching) ...[
                Row(children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        for (final (k, name) in [(_Kind.tracks, 'Titres'), (_Kind.albums, 'Albums'), (_Kind.artists, 'Artistes')]) ...[
                          Choice(name, on: _kind == k, onTap: () => setState(() => _kind = k)),
                          const SizedBox(width: 8),
                        ],
                      ]),
                    ),
                  ),
                  if (_kind == _Kind.tracks && list.isNotEmpty) ...[
                    RoundButton(AppIcons.shuffle, label: 'Aléatoire', size: 38, onTap: () => context.player.playAll(list, origin: 'Tous les titres', shuffled: true)),
                    const SizedBox(width: 8),
                    Builder(builder: (context) => RoundButton(AppIcons.sort, label: 'Trier', size: 38, onTap: () => _pickSort(context))),
                  ],
                ]),
                const SizedBox(height: 12),
              ],
              Expanded(
                child: Stack(children: [
                  Positioned.fill(
                    child: searching
                        ? _results(context, list)
                        : switch (_kind) {
                            _Kind.tracks => _tracks(list, wide),
                            _Kind.albums => _AlbumGrid(library.albums),
                            _Kind.artists => _ArtistGrid(library.artists),
                          },
                  ),
                  Positioned(left: 0, right: 0, bottom: 0, child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: PicksBar(_picks, tracks: list)))),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }

  Widget _tracks(List<Track> list, bool wide) {
    if (list.isEmpty) {
      return EmptyState(icon: AppIcons.note, text: 'Ajoute ta musique', action: 'Choisir des fichiers', onAction: () => pickFiles(context), second: 'Tout un dossier', onSecond: () => pickFolder(context));
    }
    // Le panneau reste en place, seules les lignes défilent.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Surface(
        child: SoftEdges(child: Scrollbar(
          controller: _scroll,
          interactive: true,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 72),
              sliver: TrackSliver(tracks: list, picks: _picks, origin: 'Tous les titres', card: false, showAlbum: wide, plays: _sort == TrackSort.plays),
            ),
          ]),
        )),
      ),
    );
  }

  Widget _results(BuildContext context, List<Track> tracks) {
    final library = context.library, q = _asked;
    final albums = [for (final a in library.albums) if (containsWords(fold('${a.title} ${a.artist}'), q)) a];
    final artists = [for (final a in library.artists) if (containsWords(a.key, q)) a];
    final lists = [for (final p in library.playlists) if (containsWords(fold(p.name), q)) p];
    final named = {for (final t in tracks) t.id};
    final lines = [for (final h in _lines) if (!named.contains(h.track.id)) h];
    if (tracks.isEmpty && albums.isEmpty && artists.isEmpty && lists.isEmpty && lines.isEmpty) {
      return const Align(alignment: Alignment.topCenter, child: Padding(padding: EdgeInsets.only(top: 40), child: EmptyState(icon: AppIcons.search, text: 'Rien trouvé')));
    }
    SliverToBoxAdapter title(String s) => SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(8, 6, 8, 10), child: Text(s, style: Da.section)));
    const gap = SliverToBoxAdapter(child: SizedBox(height: 14));
    return SoftEdges(child: Scrollbar(
      controller: _scroll,
      child: CustomScrollView(controller: _scroll, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, slivers: [
        if (artists.isNotEmpty || albums.isNotEmpty || lists.isNotEmpty) ...[
          title([if (artists.isNotEmpty) 'Artistes', if (albums.isNotEmpty) 'Albums', if (lists.isNotEmpty) 'Playlists'].join(' et ')),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 108 + GroupTile.below(context),
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final a in artists.take(12))
                  _found(a.name, 'Artiste', Cover(a.cover, size: 104, icon: AppIcons.artist), () => context.nav.push(DetailPage.artist(a.name)), (at) => showGroupMenu(context, a.name, a.tracks, at: at)),
                for (final a in albums.take(30))
                  _found(a.title, a.artist, Cover(a.cover, size: 104, icon: AppIcons.disc), () => context.nav.push(DetailPage.album(a.key)), (at) => showGroupMenu(context, a.title, a.tracks, at: at)),
                for (final p in lists.take(12))
                  _found(p.name, count(p.tracks.length, 'titre'), Mosaic(p.covers, size: 104), () => context.nav.push(DetailPage.playlist(p.id)), (at) => showPlaylistMenu(context, p, at: at)),
              ]),
            ),
          ),
          gap,
        ],
        if (tracks.isNotEmpty) ...[title('Titres'), TrackSliver(tracks: tracks, picks: _picks, origin: 'Recherche'), gap],
        if (lines.isNotEmpty) ...[
          title('Dans les paroles'),
          TrackSliver(tracks: [for (final h in lines) h.track], picks: _picks, origin: 'Paroles', subtitle: (t) => lines.firstWhere((h) => h.track.id == t.id).line),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 72)),
      ]),
    ));
  }

  Widget _found(String name, String detail, Widget image, VoidCallback open, void Function(Offset?) menu) => Padding(
        padding: const EdgeInsets.only(right: 14),
        child: SizedBox(width: 104, child: GroupTile(name: name, detail: detail, image: image, onTap: open, onMenu: menu, size: 104)),
      );
}

/// Grille qui adapte le nombre de colonnes à la largeur.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.length, required this.tile, this.controller, this.minWidth = 150, this.padding = EdgeInsets.zero});

  final int length;
  final Widget Function(BuildContext context, int index, double size) tile;
  final ScrollController? controller;
  final double minWidth;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const gap = 18.0;
        final columns = math.max(2, ((box.maxWidth + gap) / (minWidth + gap)).floor());
        final size = (box.maxWidth - padding.horizontal - gap * (columns - 1)) / columns;
        return SoftEdges(child: GridView.builder(
          controller: controller,
          padding: padding + const EdgeInsets.only(bottom: 72),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, crossAxisSpacing: gap, mainAxisSpacing: gap, mainAxisExtent: size + GroupTile.below(context)),
          itemCount: length,
          itemBuilder: (context, i) => tile(context, i, size),
        ));
      });
}

class _AlbumGrid extends StatelessWidget {
  const _AlbumGrid(this.albums);

  final List<Album> albums;

  @override
  Widget build(BuildContext context) => albums.isEmpty
      ? const EmptyState(icon: AppIcons.disc, text: "Pas encore d'album")
      : TileGrid(length: albums.length, tile: (_, i, size) => AlbumTile(albums[i], size: size, showArtist: true));
}

class _ArtistGrid extends StatelessWidget {
  const _ArtistGrid(this.artists);

  final List<Artist> artists;

  @override
  Widget build(BuildContext context) => artists.isEmpty
      ? const EmptyState(icon: AppIcons.artist, text: "Pas encore d'artiste")
      : TileGrid(
          length: artists.length,
          tile: (context, i, size) => GroupTile(
            name: artists[i].name,
            detail: count(artists[i].tracks.length, 'titre'),
            image: Cover(artists[i].cover, size: size, icon: AppIcons.artist),
            onTap: () => context.nav.push(DetailPage.artist(artists[i].name)),
            onMenu: (at) => showGroupMenu(context, artists[i].name, artists[i].tracks, at: at),
            size: size,
          ),
        );
}
