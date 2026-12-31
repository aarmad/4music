/// Réglages, place occupée et corbeille.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/paths.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static void show(BuildContext context) => unawaited(openSheet<void>(context, const SettingsPage()));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([context.prefs, context.library]),
        builder: (context, _) {
          final prefs = context.prefs, library = context.library, app = context.app;
          return Frame(
            title: 'Réglages',
            child: SoftEdges(child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              SettingsCard('Lecture', [
                SwitchRow('Volume égal', on: prefs.evenVolume, onChanged: (v) => prefs.setFlag('volume_egal', v)),
                SwitchRow('Continuer après la file', on: prefs.endless, onChanged: (v) => prefs.setFlag('lecture_continue', v)),
              ]),
              const SizedBox(height: 12),
              const _Space(),
              const SizedBox(height: 12),
              SettingsCard(null, [
                LinkRow(AppIcons.trash, 'Corbeille', library.trash.isEmpty ? '' : number(library.trash.length), () => openSheet<void>(context, const TrashPage())),
                LinkRow(AppIcons.note, 'Licences', '', () => showLicensePage(context: context, applicationName: '4music', applicationVersion: app.version)),
              ]),
              const SizedBox(height: 18),
              Center(child: Text('4music ${app.version}', style: Da.soft)),
            ])),
          );
        },
      );
}

class SettingsCard extends StatelessWidget {
  const SettingsCard(this.title, this.children, {super.key});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Surface(
        padding: EdgeInsets.fromLTRB(6, title == null ? 8 : 14, 6, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null) Padding(padding: const EdgeInsets.fromLTRB(10, 0, 10, 6), child: Text(title!, style: Da.section)),
          ...children,
        ]),
      );
}

class SwitchRow extends StatelessWidget {
  const SwitchRow(this.name, {super.key, required this.on, required this.onChanged, this.detail});

  final String name;
  final String? detail;
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
        toggled: on,
        child: Tap(
          onTap: () => onChanged(!on),
          label: name,
          radius: 22,
          builder: (_, lit) => AnimatedContainer(
            duration: Da.fast,
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: lit ? Da.w10 : const Color(0x00ffffff), borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: Da.text),
                  if (detail != null) Text(detail!, style: Da.soft.copyWith(height: 1.35)),
                ]),
              ),
              const SizedBox(width: 12),
              IgnorePointer(child: ExcludeSemantics(child: ExcludeFocus(child: Toggle(on: on, onChanged: (_) {}, label: name)))),
            ]),
          ),
        ),
      );
}

class LinkRow extends StatelessWidget {
  const LinkRow(this.icon, this.name, this.detail, this.onTap, {super.key});

  final AppIcons icon;
  final String name, detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        radius: 22,
        builder: (_, lit) => AnimatedContainer(
          duration: Da.fast,
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: lit ? Da.w10 : const Color(0x00ffffff), borderRadius: BorderRadius.circular(22)),
          child: Row(children: [
            AppIcon(icon),
            const SizedBox(width: 12),
            Expanded(child: Text(name, style: Da.text)),
            Text(detail, style: Da.bold),
          ]),
        ),
      );
}

/// Place prise par la musique et les pochettes.
class _Space extends StatefulWidget {
  const _Space();

  @override
  State<_Space> createState() => _SpaceState();
}

class _SpaceState extends State<_Space> {
  int? _covers;

  @override
  void initState() {
    super.initState();
    final paths = context.app.paths;
    AppPaths.sizeOf(paths.covers).then((v) {
      if (mounted) setState(() => _covers = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tracks = context.library.tracks;
    final music = tracks.fold(0, (s, t) => s + t.size), all = music + (_covers ?? 0);
    final time = tracks.fold(Duration.zero, (d, t) => d + t.duration);
    final lossless = tracks.where((t) => t.isLossless).length;
    return Surface(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Sur cet appareil', style: Da.bold.copyWith(color: Da.w84)),
        const SizedBox(height: 7),
        Text(bytes(all), style: Da.section.copyWith(fontSize: 24, height: 1.2)),
        const SizedBox(height: 2),
        Text([count(tracks.length, 'titre'), if (tracks.isNotEmpty) span(time), if (lossless > 0) '${number(lossless)} en FLAC'].join(' · '), style: Da.text.copyWith(color: Da.w76)),
      ]),
    );
  }
}

/// Morceaux supprimés, gardés trente jours.
class TrashPage extends StatelessWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.library,
        builder: (context, _) {
          final library = context.library, list = library.trash;
          final now = DateTime.now().millisecondsSinceEpoch;
          int daysLeft(Track t) => Library.trashDays - ((now - t.deletedAt!) / 86400000).floor();
          return Frame(
            title: 'Corbeille',
            bottom: list.isEmpty
                ? null
                : Row(children: [
                    Expanded(child: WordButton('Tout remettre', onTap: () => library.restore([for (final t in list) t.id]))),
                    const SizedBox(width: 10),
                    Expanded(
                      child: WordButton('Vider', kind: ButtonKind.danger, onTap: () async {
                        final ok = await confirm(
                          context,
                          title: 'Vider la corbeille ?',
                          text: '${count(list.length, 'titre')} ${list.length < 2 ? 'sera effacé' : 'seront effacés'} pour de bon de cet appareil, avec ${list.length < 2 ? 'ses' : 'leurs'} paroles.',
                          yes: 'Vider',
                        );
                        if (ok) await library.purge([for (final t in list) t.id]);
                      }),
                    ),
                  ]),
            child: list.isEmpty
                ? const EmptyState(icon: AppIcons.trash, text: 'La corbeille est vide')
                : Surface(
                    child: SoftEdges(child: ListView.builder(
                      padding: const EdgeInsets.all(8),
                      itemExtent: TrackRow.height,
                      itemCount: list.length,
                      itemBuilder: (context, i) => TrackRow(
                        list[i],
                        subtitle: '${list[i].by} · encore ${count(daysLeft(list[i]).clamp(1, Library.trashDays), 'jour')}',
                        onTap: () => _choose(context, list[i]),
                        trailing: PlainButton(AppIcons.restore, label: 'Remettre', iconSize: 20, onTap: () => library.restore([list[i].id])),
                      ),
                    )),
                  ),
          );
        },
      );

  void _choose(BuildContext context, Track t) {
    final library = context.library;
    unawaited(showActions(context, [
      MenuItem(AppIcons.restore, 'Remettre', () => library.restore([t.id])),
      MenuItem(AppIcons.trash, 'Effacer pour de bon', danger: true, () async {
        final ok = await confirm(context, title: 'Effacer « ${t.title} » ?', text: "Il sera effacé pour de bon de cet appareil. Ton fichier d'origine n'est pas touché.", yes: 'Effacer');
        if (ok) await library.purge([t.id]);
      }),
    ]));
  }
}
