/// Playlists et listes automatiques.
library;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'detail_page.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'stats_page.dart';
import 'tracks_page.dart';

class PlaylistsPage extends StatelessWidget {
  const PlaylistsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final wide = Da.isWide(context), edge = wide ? 24.0 : 14.0;
    return ListenableBuilder(
      listenable: context.library,
      builder: (context, _) {
        final library = context.library, lists = library.playlists;
        final toCheck = SmartList.toCheck.of(library).length, liked = library.favorites.length;
        final shortcuts = [
          (AppIcons.heartFull, 'Favoris', liked, () => context.nav.push(DetailPage.smart(SmartList.favorites))),
          (AppIcons.chart, 'Écoutes', null, () => context.nav.push(const StatsPage())),
          (AppIcons.clock, 'Historique', null, () => context.nav.push(const HistoryPage())),
          if (toCheck > 0) (AppIcons.alert, 'À vérifier', toCheck, () => context.nav.push(DetailPage.smart(SmartList.toCheck))),
          (AppIcons.plus, 'Derniers ajouts', null, () => context.nav.push(DetailPage.smart(SmartList.added))),
          (AppIcons.volume, 'Plus écoutés', null, () => context.nav.push(DetailPage.smart(SmartList.mostPlayed))),
        ];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: SizedBox(
              height: 42,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: edge),
                itemCount: shortcuts.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => _Shortcut(shortcuts[i].$1, shortcuts[i].$2, shortcuts[i].$3, shortcuts[i].$4),
              ),
            ),
          ),
          Expanded(
            child: lists.isEmpty
                ? const EmptyState(icon: AppIcons.queue, text: 'Pas encore de playlist')
                : TileGrid(
                    padding: EdgeInsets.symmetric(horizontal: edge),
                    length: lists.length,
                    tile: (context, i, size) => GroupTile(
                      name: lists[i].name,
                      detail: count(lists[i].tracks.length, 'titre'),
                      image: Mosaic(lists[i].covers, size: size),
                      onTap: () => context.nav.push(DetailPage.playlist(lists[i].id)),
                      onMenu: (at) => showPlaylistMenu(context, lists[i], at: at),
                      size: size,
                    ),
                  ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(edge, 8, edge, 14),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 260 : double.infinity),
                child: WordButton('Nouvelle playlist', kind: ButtonKind.main, onTap: () => createPlaylist(context)),
              ),
            ),
          ),
        ]);
      },
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut(this.icon, this.name, this.amount, this.onTap);

  final AppIcons icon;
  final String name;
  final int? amount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        radius: 21,
        builder: (_, lit) => Glass(
          radius: 21,
          lit: lit,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(13, 0, 16, 0),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(icon, size: 20, color: icon == AppIcons.alert ? Da.alert : null),
              const SizedBox(width: 9),
              Text(name, style: Da.text),
              if (amount != null && amount! > 0) ...[const SizedBox(width: 7), Text(number(amount!), style: Da.text.copyWith(color: Da.w84))],
            ]),
          ),
        ),
      );
}
