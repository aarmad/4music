/// Accueil : rangées d'albums, de mix et d'artistes, avec la pochette choisie
/// en grand derrière.
library;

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
import 'carousel.dart';
import 'da.dart';
import 'detail_page.dart';
import 'home_cards.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';

/// Une tuile de l'accueil et ce qu'elle joue.
class _Pick {
  const _Pick({required this.id, required this.name, required this.by, required this.tracks, this.covers = const [], this.page, this.icon = AppIcons.disc});

  final String id, name, by;
  final List<Track> tracks;
  final List<String> covers;
  final Widget Function()? page;
  final AppIcons icon;

  String get detail => tracks.length == 1 ? by : '$by · ${count(tracks.length, 'titre')}';
}

class _Shelf {
  const _Shelf(this.name, this.picks);

  final String name;
  final List<_Pick> picks;
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String? _name;
  final Map<String, String> _chosen = {};
  List<_Shelf> _shelves = const [];
  Object? _stamp;
  final ScrollController _names = ScrollController();

  @override
  void dispose() {
    _names.dispose();
    super.dispose();
  }

  static _Pick _album(Album a) => _Pick(id: 'album:${a.key}', name: a.title, by: a.artist, tracks: a.tracks, covers: [?a.cover], page: () => DetailPage.album(a.key));
  static _Pick _single(Track t) => _Pick(id: 'titre:${t.id}', name: t.title, by: t.by, tracks: [t], covers: [?t.cover], icon: AppIcons.note);

  /// Albums des morceaux donnés, sans répétition, dans le même ordre.
  static List<_Pick> _groups(Library l, List<Track> tracks, int max) {
    final out = <String, _Pick>{};
    for (final t in tracks) {
      if (out.length >= max) break;
      final a = l.albumOf(t);
      final p = a == null || a.tracks.length == 1 ? _single(t) : _album(a);
      out.putIfAbsent(p.id, () => p);
    }
    return out.values.toList();
  }

  List<_Shelf> _read(Library l) {
    final mixes = dailyMixes(l);
    final artists = [...l.artists]..sort((a, b) {
        int plays(Artist x) => x.tracks.fold(0, (s, t) => s + t.plays);
        final c = plays(b).compareTo(plays(a));
        return c != 0 ? c : b.tracks.length.compareTo(a.tracks.length);
      });
    final albums = [...l.albums]..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return [
      _Shelf('Récents', _groups(l, l.recent, 30)),
      _Shelf('Mix', [for (final m in mixes) _Pick(id: 'mix:${m.id}', name: m.title, by: m.subtitle, tracks: m.tracks, covers: m.covers, icon: AppIcons.mix, page: () => DetailPage.mix(m))]),
      _Shelf('Albums', [for (final a in albums) _album(a)]),
      _Shelf('Artistes', [for (final a in artists.take(200)) _Pick(id: 'artiste:${a.key}', name: a.name, by: 'Artiste', tracks: a.tracks, covers: [?a.cover], icon: AppIcons.artist, page: () => DetailPage.artist(a.name))]),
      _Shelf('Favoris', [for (final t in l.favorites) _single(t)]),
      _Shelf('Ajouts', _groups(l, l.tracks, 30)),
    ].where((s) => s.picks.isNotEmpty).toList();
  }

  void _play(BuildContext context, _Pick p) {
    // Un titre seul emmène avec lui ceux de sa rangée.
    if (p.tracks.length == 1) {
      final row = [for (final x in _shelves.firstWhere((s) => s.picks.contains(p)).picks) if (x.tracks.length == 1) x.tracks.single];
      context.player.playAll(row, index: math.max(0, row.indexOf(p.tracks.single)), origin: p.name, shuffled: false);
      return;
    }
    context.player.playAll(p.tracks, index: 0, origin: p.name, shuffled: false);
  }

  void _menu(BuildContext context, _Pick p, Offset? at) => p.tracks.length == 1
      ? showTrackMenu(context, p.tracks, at: at)
      : showGroupMenu(context, p.name, p.tracks, at: at, onOpen: p.page == null ? null : () => context.nav.push(p.page!()));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.library,
        builder: (context, _) {
          final library = context.library;
          if (library.tracks.isEmpty) {
            return EmptyState(
              icon: AppIcons.note,
              text: 'Ajoute ta musique',
              action: 'Choisir des fichiers',
              onAction: () => pickFiles(context),
              second: 'Tout un dossier',
              onSecond: () => pickFolder(context),
            );
          }
          // Le regroupement coûte un peu : il n'est refait que si la liste a changé.
          final day = DateTime.now();
          final stamp = (identityHashCode(library.tracks), day.day);
          if (stamp != _stamp) {
            _stamp = stamp;
            _shelves = _read(library);
          }
          final shelf = _shelves.firstWhere((s) => s.name == _name, orElse: () => _shelves.first);
          final at = math.max(0, shelf.picks.indexWhere((p) => p.id == _chosen[shelf.name]));
          return Da.isWide(context) ? _wide(context, shelf, at) : _phone(context, shelf, at);
        },
      );

  Widget _carousel(BuildContext context, _Shelf shelf, int at, double tall, double left) => Carousel(
        key: ValueKey(shelf.name),
        tall: tall,
        left: left,
        index: at,
        onIndex: (i) => setState(() => _chosen[shelf.name] = shelf.picks[i].id),
        tiles: [
          for (final p in shelf.picks)
            Tile(
              id: p.id,
              name: p.name,
              image: (size) => Mosaic(p.covers, size: size, icon: p.icon),
              onOpen: () => p.page == null ? _play(context, p) : context.nav.push(p.page!()),
              onMenu: (at) => _menu(context, p, at),
            ),
        ],
      );

  Widget _shelfNames(_Shelf shelf, {EdgeInsets padding = EdgeInsets.zero}) => SizedBox(
        height: 34,
        child: ListView.separated(
          controller: _names,
          scrollDirection: Axis.horizontal,
          padding: padding,
          itemCount: _shelves.length,
          separatorBuilder: (_, _) => const SizedBox(width: 3),
          itemBuilder: (context, i) {
            final s = _shelves[i], on = s == shelf;
            return Tap(
              onTap: () => setState(() => _name = s.name),
              selected: on,
              radius: 17,
              builder: (_, lit) => CustomPaint(
                foregroundPainter: on ? const Rim(17) : null,
                child: AnimatedContainer(
                  duration: Da.fast,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: on ? Da.panel.withValues(alpha: .78) : (lit ? Da.w10 : const Color(0x00ffffff)), borderRadius: BorderRadius.circular(17)),
                  child: Text.rich(
                    TextSpan(text: s.name, children: [TextSpan(text: '  ${number(s.picks.length)}', style: const TextStyle(fontWeight: FontWeight.w500, color: Da.w84))]),
                    style: Da.bold.copyWith(color: on ? Da.ink : Da.w84),
                  ),
                ),
              ),
            );
          },
        ),
      );

  Widget _phone(BuildContext context, _Shelf shelf, int at) {
    final p = shelf.picks[at];
    return LayoutBuilder(builder: (context, box) {
      // Tuile de 172 sur l'écran de la maquette, plus petite si la place manque.
      final tall = (box.maxHeight * .235).clamp(104.0, 190.0);
      return Stack(children: [
        Positioned(top: 0, right: 0, width: box.maxWidth * .9, height: box.maxHeight * .6, child: Art(p.covers.firstOrNull, shape: ArtShape.corner)),
        Column(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Da.title),
            const SizedBox(height: 5),
            Text(p.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.w86, shadows: Da.shadow)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 18),
          child: Row(children: [
            Expanded(child: WordButton('Jouer', kind: ButtonKind.main, icon: AppIcons.play, onTap: () => _play(context, p))),
            const SizedBox(width: 10),
            Expanded(child: WordButton('À la suite', onTap: () => queueUp(context, p.tracks))),
          ]),
        ),
        _shelfNames(shelf, padding: const EdgeInsets.symmetric(horizontal: 14)),
        SizedBox(height: tall * 1.314, child: _carousel(context, shelf, at, tall, 20)),
        ]),
      ]);
    });
  }

  Widget _wide(BuildContext context, _Shelf shelf, int at) {
    final p = shelf.picks[at];
    return LayoutBuilder(builder: (context, box) {
      final tall = (box.maxHeight * .27).clamp(120.0, 250.0);
      final cards = box.maxHeight - tall * 1.26 - 180;
      return Stack(children: [
        Positioned(top: 0, right: 0, width: box.maxWidth * .8, height: box.maxHeight * .84, child: Art(p.covers.firstOrNull, shape: ArtShape.wideCorner, alignment: const Alignment(0, -.56))),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Sous la barre du haut, qui est posée par-dessus.
          const SizedBox(height: 74),
          Expanded(
            child: cards < 220
                ? const SizedBox.shrink()
                : Padding(padding: const EdgeInsets.symmetric(horizontal: 28), child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 380), child: const HomeCards()))),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 18, 32, 22),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.title.copyWith(fontSize: 40)),
                  const SizedBox(height: 5),
                  Text(p.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.w86, shadows: Da.shadow)),
                ]),
              ),
              const SizedBox(width: 28),
              WordButton('Jouer', kind: ButtonKind.main, icon: AppIcons.play, grow: false, onTap: () => _play(context, p)),
              const SizedBox(width: 10),
              WordButton('À la suite', grow: false, onTap: () => queueUp(context, p.tracks)),
            ]),
          ),
          SizedBox(
            height: tall * 1.26,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned.fill(child: _carousel(context, shelf, at, tall, 46)),
              Positioned(left: 46 + tall + 24, right: 24, top: 0, child: _shelfNames(shelf)),
            ]),
          ),
          const SizedBox(height: 14),
        ]),
      ]);
    });
  }
}
