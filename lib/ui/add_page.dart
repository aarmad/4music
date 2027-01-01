/// Ajouts : ce qui vient d'être ajouté et où ça en est.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../import/importer.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'track_page.dart';

class AddPage extends StatefulWidget {
  const AddPage({super.key});

  static bool _open = false;

  /// Ouvre la page, sauf si elle est déjà là.
  static void show(BuildContext context) {
    if (_open) return;
    _open = true;
    unawaited(openSheet<void>(context, const AddPage()).whenComplete(() => _open = false));
  }

  @override
  State<AddPage> createState() => _AddPageState();
}

class _AddPageState extends State<AddPage> {
  @override
  Widget build(BuildContext context) {
    final importer = context.app.importer;
    return ListenableBuilder(
      listenable: Listenable.merge([importer, context.library]),
      builder: (context, _) {
        final items = importer.items.reversed.toList();
        final left = importer.left;
        final done = items.length - left;
        return Frame(
          title: 'Ajouts',
          actions: [
            if (items.any((i) => i.isOver)) SizedBox(width: 92, child: WordButton('Ranger', height: 42, onTap: importer.clear)),
          ],
          bottom: Row(children: [
            Expanded(child: WordButton('Choisir des fichiers', kind: ButtonKind.main, icon: AppIcons.plus, onTap: () => pickFiles(context))),
            const SizedBox(width: 10),
            RoundButton(AppIcons.folder, label: 'Tout un dossier', size: 50, onTap: () => pickFolder(context)),
          ]),
          child: items.isEmpty
              ? EmptyState(icon: AppIcons.note, text: Platform.isAndroid ? 'MP3, FLAC et .lrc' : 'Dépose tes MP3, FLAC et .lrc')
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (items.length > 1) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(children: [
                        Expanded(child: Text(left == 0 ? '${count(items.length, 'fichier')} rangés' : '${number(done)} sur ${number(items.length)}', style: Da.section)),
                        if (items.where((i) => i.state == ItemState.failed).length case final n when n > 0) Text(count(n, 'refusé'), style: Da.text.copyWith(color: Da.alert)),
                      ]),
                    ),
                    const SizedBox(height: 10),
                    ProgressBar(items.isEmpty ? 0 : done / items.length),
                    const SizedBox(height: 14),
                  ],
                  Expanded(
                    child: SoftEdges(child: ListView.separated(
                      padding: const EdgeInsets.only(bottom: 14),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, i) => _Card(items[i], key: ObjectKey(items[i])),
                    )),
                  ),
                ]),
        );
      },
    );
  }
}

class ProgressBar extends StatelessWidget {
  const ProgressBar(this.value, {super.key});

  /// Entre 0 et 1.
  final double value;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: double.infinity,
          height: 8,
          child: ColoredBox(
            color: Da.w20,
            child: AnimatedFractionallySizedBox(
              duration: Da.slide,
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0, 1),
              child: const DecoratedBox(decoration: BoxDecoration(color: Da.accent, borderRadius: BorderRadius.all(Radius.circular(4)))),
            ),
          ),
        ),
      );
}

class _Card extends StatelessWidget {
  const _Card(this.item, {super.key});

  final ImportItem item;

  @override
  Widget build(BuildContext context) {
    final t = item.trackId == null ? null : context.library.track(item.trackId!);
    final failed = item.state == ItemState.failed;
    return Surface(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Cover(t?.cover, size: 56, radius: 12.6, icon: item.source.isLyrics ? AppIcons.lyrics : (item.source.isPlaylist ? AppIcons.queue : AppIcons.note)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t?.title ?? item.playlist ?? item.source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.section),
              Text(_state(t), maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: failed ? Da.alert : Da.w76)),
            ]),
          ),
          const SizedBox(width: 10),
          switch (item.state) {
            ItemState.waiting || ItemState.working => const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3, color: Da.accent)),
            ItemState.failed => const AppIcon(AppIcons.alert, color: Da.alert),
            _ => const _Done(),
          },
        ]),
        if (t != null && t.toCheck) ...[
          const SizedBox(height: 10),
          Row(children: [
            const AppIcon(AppIcons.alert, size: 19, color: Da.alert),
            const SizedBox(width: 9),
            Expanded(child: Text('Infos à vérifier', style: Da.text)),
            SoftButton('Vérifier', grow: false, onTap: () => openSheet<void>(context, TrackPage(t.id))),
          ]),
        ] else if (t != null && item.state == ItemState.added)
          _Steps(t),
      ]),
    );
  }

  String _state(Track? t) => switch (item.state) {
        ItemState.waiting => 'En attente',
        ItemState.working => 'Copie en cours',
        ItemState.added => t == null ? 'Ajouté' : t.by,
        ItemState.known => 'Déjà dans ta bibliothèque',
        ItemState.restored => 'Sorti de la corbeille',
        ItemState.attached => item.message ?? 'Paroles ajoutées',
        ItemState.failed => item.message ?? 'Fichier illisible',
      };
}

class _Done extends StatelessWidget {
  const _Done();

  @override
  Widget build(BuildContext context) => Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: Da.good, shape: BoxShape.circle),
        child: const AppIcon(AppIcons.check, size: 15, color: Da.on, plain: true),
      );
}

/// Recherches encore en cours pour un morceau : infos, pochette, paroles.
class _Steps extends StatelessWidget {
  const _Steps(this.track);

  final Track track;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: context.app.worker, builder: _bars);

  Widget _bars(BuildContext context, Widget? _) => FutureBuilder(
        future: context.library.tasksOf(track.id),
        builder: (context, tasks) {
          final prefs = context.prefs;
          final open = {for (final t in tasks.data ?? const <TrackTask>[]) if (t.state == TaskState.pending || t.state == TaskState.running) t.kind};
          final steps = [
            if (prefs.findInfos) ('Infos', !open.contains(TaskKind.infos)),
            if (prefs.findInfos) ('Pochette', !open.contains(TaskKind.cover)),
            if (prefs.findLyrics) ('Paroles', !open.contains(TaskKind.lyrics)),
          ];
          if (!tasks.hasData || steps.every((s) => s.$2)) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 3),
            child: Row(children: [
              for (final (i, (name, done)) in steps.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ProgressBar(done ? 1 : 0),
                    const SizedBox(height: 5),
                    Text(name, maxLines: 1, style: Da.text.copyWith(color: done ? Da.ink : Da.w76)),
                  ]),
                ),
              ],
            ]),
          );
        },
      );
}
