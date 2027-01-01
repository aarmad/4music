/// Ce qu'on peut faire d'un morceau, d'un album ou d'une playlist. Les mêmes
/// gestes servent partout.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../data/mixes.dart';
import '../import/importer.dart';
import '../platform/android.dart';
import 'add_page.dart';
import 'basics.dart';
import 'da.dart';
import 'detail_page.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'queue_page.dart';
import 'track_page.dart';

/// Menu d'un ou plusieurs morceaux.
Future<void> showTrackMenu(BuildContext context, List<Track> tracks, {Offset? at, VoidCallback? onSelect, MenuItem? extra, bool queued = false}) {
  final one = tracks.length == 1 ? tracks.single : null;
  final liked = tracks.every((t) => t.isFavorite);
  final album = one == null ? null : context.library.albumOf(one);
  return showActions(
    context,
    at: at,
    head: _MenuHead(tracks),
    [
      if (!queued) ...[
        MenuItem(AppIcons.play, 'Jouer ensuite', () => queueUp(context, tracks, next: true)),
        MenuItem(AppIcons.queue, 'À la suite', () => queueUp(context, tracks)),
      ],
      MenuItem(AppIcons.addTo, 'Dans une playlist', () => addToPlaylist(context, tracks)),
      MenuItem(liked ? AppIcons.heartFull : AppIcons.heart, liked ? 'Retirer des favoris' : 'En favori', () => toggleFavorite(context, tracks)),
      if (one != null) ...[
        if (album != null) MenuItem(AppIcons.disc, "Voir l'album", () => context.nav.push(DetailPage.album(album.key))),
        if (one.artist != null) MenuItem(AppIcons.artist, "Voir l'artiste", () => openArtist(context, one)),
        MenuItem(AppIcons.mix, 'Titres proches', () => playSimilar(context, one)),
        MenuItem(AppIcons.edit, 'Infos et paroles', () => openSheet<void>(context, TrackPage(one.id))),
      ],
      if (one == null) MenuItem(AppIcons.edit, 'Corriger ensemble', () => openSheet<void>(context, ManyPage([for (final t in tracks) t.id]))),
      if (context.prefs.findInfos || context.prefs.findLyrics) MenuItem(AppIcons.search, 'Chercher en ligne', () => searchOnline(context, tracks)),
      if (onSelect != null) MenuItem(AppIcons.check, 'Choisir plusieurs', onSelect),
      ?extra,
      MenuItem(AppIcons.trash, 'Supprimer', () => discardTracks(context, tracks), danger: true),
    ],
  );
}

class _MenuHead extends StatelessWidget {
  const _MenuHead(this.tracks);

  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final t = tracks.first;
    return Row(children: [
      Cover(t.cover, size: 48),
      const SizedBox(width: 14),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tracks.length == 1 ? t.title : count(tracks.length, 'titre'), maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.section),
          Text(tracks.length == 1 ? t.by : span(tracks.fold(Duration.zero, (d, t) => d + t.duration)), maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.soft),
        ]),
      ),
    ]);
  }
}

/// Un morceau peut avoir plusieurs artistes : on demande alors lequel.
void openArtist(BuildContext context, Track t) {
  final names = allArtists(t.artist!);
  if (names.length == 1) return context.nav.push(DetailPage.artist(names.single));
  unawaited(showActions(context, [
    for (final n in names) MenuItem(AppIcons.artist, n, () => context.nav.push(DetailPage.artist(n))),
  ]));
}

void queueUp(BuildContext context, List<Track> tracks, {bool next = false}) {
  if (tracks.isEmpty) return;
  final empty = context.player.isEmpty;
  unawaited(next ? context.player.playNext(tracks) : context.player.addNext(tracks));
  if (empty) return;
  final what = tracks.length == 1 ? 'Ajouté' : '${count(tracks.length, 'titre')} ajoutés';
  Toast.show(context, next ? '$what, juste après' : '$what à la suite');
}

Future<void> playSimilar(BuildContext context, Track t) async {
  final more = similar(context.library, [t], except: {t.id}, count: 40);
  await context.player.playAll([t, ...more], index: 0, origin: 'Proche de ${t.title}', shuffled: false);
}

Future<void> toggleFavorite(BuildContext context, List<Track> tracks) async {
  final on = !tracks.every((t) => t.isFavorite);
  await context.library.favorite([for (final t in tracks) t.id], on);
}

/// Met à la corbeille, après confirmation, avec de quoi revenir en arrière.
Future<void> discardTracks(BuildContext context, List<Track> tracks) async {
  final library = context.library;
  final one = tracks.length == 1;
  final ok = await confirm(
    context,
    title: one ? 'Supprimer « ${tracks.single.title} » ?' : 'Supprimer ${count(tracks.length, 'titre')} ?',
    text: '${one ? 'Il reste' : 'Ils restent'} ${Library.trashDays} jours dans la corbeille. ${one ? 'Ton fichier d\'origine n\'est' : 'Tes fichiers d\'origine ne sont'} pas ${one ? 'touché' : 'touchés'}.',
    yes: 'Supprimer',
  );
  if (!ok) return;
  final ids = [for (final t in tracks) t.id];
  await library.discard(ids);
  if (context.mounted) {
    Toast.show(context, one ? 'À la corbeille' : '${count(ids.length, 'titre')} à la corbeille', action: 'Annuler', onAction: () => library.restore(ids));
  }
}

/// Choisit une playlist, ou en crée une.
Future<void> addToPlaylist(BuildContext context, List<Track> tracks) async {
  final library = context.library;
  final ids = [for (final t in tracks) t.id];
  final id = await showPanel<String>(context, builder: (context) => _PlaylistPicker(tracks.length));
  if (id == null || !context.mounted) return;
  if (id.isEmpty) return createPlaylist(context, ids);
  final list = library.playlist(id);
  if (list == null) return;
  final inside = {for (final t in list.tracks) t.id};
  final already = [for (final t in ids) if (inside.contains(t)) t];
  await library.addToPlaylist(id, ids);
  if (!context.mounted) return;
  if (already.isEmpty) return Toast.show(context, 'Ajouté à ${list.name}');
  Toast.show(
    context,
    ids.length == 1 ? 'Déjà dans ${list.name}' : '${count(already.length, 'titre')} déjà dans ${list.name}',
    action: 'Ajouter encore',
    onAction: () => library.addToPlaylist(id, already, again: true),
  );
}

class _PlaylistPicker extends StatelessWidget {
  const _PlaylistPicker(this.amount);

  final int amount;

  @override
  Widget build(BuildContext context) {
    final lists = context.library.playlists;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const PanelHead('Dans une playlist'),
        Flexible(
          child: SoftEdges(child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            children: [
              _PickRow(leading: const _PlusTile(), title: 'Nouvelle playlist', subtitle: count(amount, 'titre'), onTap: () => Navigator.pop(context, '')),
              for (final l in lists)
                _PickRow(leading: Mosaic(l.covers, size: 46), title: l.name, subtitle: count(l.tracks.length, 'titre'), onTap: () => Navigator.pop(context, l.id)),
            ],
          )),
        ),
      ],
    );
  }
}

class _PlusTile extends StatelessWidget {
  const _PlusTile();

  @override
  Widget build(BuildContext context) => Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: Da.w14, borderRadius: BorderRadius.circular(13.8)),
        child: const AppIcon(AppIcons.plus),
      );
}

class _PickRow extends StatelessWidget {
  const _PickRow({required this.leading, required this.title, required this.subtitle, required this.onTap});

  final Widget leading;
  final String title, subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        builder: (_, lit) => AnimatedContainer(
          duration: Da.fast,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(color: lit ? Da.w20 : const Color(0x00ffffff), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            leading,
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.row),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.rowSoft),
              ]),
            ),
          ]),
        ),
      );
}

Future<void> createPlaylist(BuildContext context, [List<String> ids = const [], String initial = '']) async {
  final library = context.library, nav = context.nav;
  final name = await askName(context, title: 'Nouvelle playlist', yes: 'Créer', initial: initial);
  if (name == null) return;
  final id = await library.createPlaylist(name, ids);
  if (ids.isEmpty) return nav.push(DetailPage.playlist(id));
  if (context.mounted) Toast.show(context, '« $name » créée', action: 'Ouvrir', onAction: () => nav.push(DetailPage.playlist(id)));
}

Future<void> showPlaylistMenu(BuildContext context, PlaylistView l, {Offset? at, VoidCallback? onRemoved}) => showActions(context, at: at, [
      MenuItem(AppIcons.play, 'Jouer ensuite', () => queueUp(context, l.tracks, next: true)),
      MenuItem(AppIcons.queue, 'À la suite', () => queueUp(context, l.tracks)),
      MenuItem(AppIcons.edit, 'Renommer', () async {
        final library = context.library;
        final name = await askName(context, title: 'Renommer', yes: 'Renommer', initial: l.name);
        if (name != null) await library.renamePlaylist(l.id, name);
      }),
      MenuItem(AppIcons.trash, 'Supprimer', danger: true, () async {
        final library = context.library;
        final ok = await confirm(context, title: 'Supprimer « ${l.name} » ?', text: 'Les morceaux restent dans ta bibliothèque.', yes: 'Supprimer');
        if (!ok) return;
        await library.removePlaylist(l.id);
        onRemoved?.call();
        if (context.mounted) Toast.show(context, 'Playlist supprimée', action: 'Annuler', onAction: () => library.restorePlaylist(l.id));
      }),
    ]);

/// Menu d'un album, d'un artiste ou d'un mix.
Future<void> showGroupMenu(BuildContext context, String name, List<Track> tracks, {Offset? at, VoidCallback? onOpen}) => showActions(context, at: at, [
      if (onOpen != null) MenuItem(AppIcons.disc, 'Ouvrir', onOpen),
      MenuItem(AppIcons.play, 'Jouer', () => context.player.playAll(tracks, origin: name)),
      MenuItem(AppIcons.next, 'Jouer ensuite', () => queueUp(context, tracks, next: true)),
      MenuItem(AppIcons.queue, 'À la suite', () => queueUp(context, tracks)),
      MenuItem(AppIcons.addTo, 'Dans une playlist', () => addToPlaylist(context, tracks)),
      MenuItem(AppIcons.edit, 'Corriger ensemble', () => openSheet<void>(context, ManyPage([for (final t in tracks) t.id]))),
      MenuItem(AppIcons.trash, 'Supprimer', () => discardTracks(context, tracks), danger: true),
    ]);

void openQueue(BuildContext context) => unawaited(openSheet<void>(context, const QueuePage()));

// --- Ajout de fichiers --------------------------------------------------------

/// Choisit des fichiers dans la fenêtre du système.
Future<void> pickFiles(BuildContext context) async {
  final List<Incoming> files;
  if (Platform.isAndroid) {
    files = await AndroidBridge.pickFiles();
  } else {
    final picked = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Musique, paroles, playlists', extensions: Importer.extensions),
        XTypeGroup(label: 'Tous les fichiers'),
      ],
      confirmButtonText: 'Ajouter',
    );
    files = await Importer.expand([for (final f in picked) f.path]);
  }
  if (context.mounted) receiveFiles(context, files);
}

Future<void> pickFolder(BuildContext context) async {
  final List<Incoming> files;
  if (Platform.isAndroid) {
    files = await AndroidBridge.pickFolder();
  } else {
    final path = await getDirectoryPath(confirmButtonText: 'Ajouter');
    if (path == null) return;
    files = await Importer.expand([path]);
  }
  if (!context.mounted) return;
  if (files.isEmpty) return Toast.show(context, 'Aucun MP3 ni FLAC ici');
  receiveFiles(context, files);
}

/// Ajoute des fichiers et montre la page des ajouts.
void receiveFiles(BuildContext context, List<Incoming> files) {
  if (files.isEmpty) return;
  unawaited(context.app.importer.add(files));
  AddPage.show(context);
}

/// Relance les recherches d'infos, de pochette et de paroles.
void searchOnline(BuildContext context, List<Track> tracks) {
  unawaited(context.app.worker.search([for (final t in tracks) t.id]));
  Toast.show(context, tracks.length > 1 ? 'Recherche de ${count(tracks.length, 'titre')}' : 'Recherche lancée');
}
