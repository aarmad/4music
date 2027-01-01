/// Réglages, place occupée et corbeille.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/paths.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../data/prefs.dart';
import '../platform/android.dart';
import '../platform/links.dart';
import '../update/updater.dart';
import 'add_page.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'track_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static void show(BuildContext context) => unawaited(openSheet<void>(context, const SettingsPage()));

  /// Celui du téléphone, comme dans les autres applis de musique.
  static Future<void> _equalizer(BuildContext context) async {
    final found = await AndroidBridge.equalizer();
    if (!found && context.mounted) Toast.show(context, 'Ce téléphone n\'a pas d\'égaliseur');
  }

  static Future<void> _widget(BuildContext context) async {
    final found = await AndroidBridge.offerWidget();
    if (!found && context.mounted) Toast.show(context, 'Pose-le depuis l\'écran d\'accueil');
  }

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
                _FadeRow(prefs.fade),
                if (Platform.isAndroid) ...[
                  LinkRow(AppIcons.sliders, 'Égaliseur', '', () => unawaited(_equalizer(context))),
                  LinkRow(AppIcons.phone, 'Widget d\'accueil', '', () => unawaited(_widget(context))),
                ],
              ]),
              const SizedBox(height: 12),
              SettingsCard('Recherches en ligne', [
                SwitchRow('Infos et pochettes', on: prefs.findInfos, onChanged: (v) => prefs.setFlag('chercher_infos', v)),
                SwitchRow('Paroles', on: prefs.findLyrics, onChanged: (v) => prefs.setFlag('chercher_paroles', v)),
                LinkRow(AppIcons.search, 'Reconnaître le son', KeysPage.state(prefs), () => openSheet<void>(context, const KeysPage())),
              ]),
              const SizedBox(height: 12),
              const UpdateCard(),
              const SizedBox(height: 12),
              const _Space(),
              const SizedBox(height: 12),
              SettingsCard(null, [
                LinkRow(AppIcons.trash, 'Corbeille', library.trash.isEmpty ? '' : number(library.trash.length), () => openSheet<void>(context, const TrashPage())),
                LinkRow(AppIcons.note, 'Licences', '', () => showLicensePage(context: context, applicationName: '4music', applicationVersion: app.version)),
              ]),
            ])),
          );
        },
      );
}

/// Version installée, version suivante, et le bouton qui va avec.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  Future<void> _install(BuildContext context) async {
    final updater = context.app.updater;
    await updater.apply();
    if (context.mounted && updater.error != null) Toast.show(context, updater.error!);
  }

  @override
  Widget build(BuildContext context) {
    final updater = context.app.updater, prefs = context.prefs;
    return ListenableBuilder(
      listenable: Listenable.merge([updater, prefs]),
      builder: (context, _) {
        final next = updater.release?.version;
        final state = switch (updater.phase) {
          UpdatePhase.idle => '4music ${updater.version}',
          UpdatePhase.checking => 'Vérification',
          UpdatePhase.current => '4music ${updater.version}, à jour',
          UpdatePhase.found => 'Version $next disponible',
          UpdatePhase.downloading => 'Version $next, ${(updater.progress * 100).floor()} %',
          UpdatePhase.ready => 'Version $next prête',
          UpdatePhase.installing => 'Installation',
          UpdatePhase.failed => updater.error!,
        };
        final (String, VoidCallback)? action = switch (updater.phase) {
          UpdatePhase.found when updater.release?.name != null => ('Télécharger', () => updater.download()),
          UpdatePhase.found => ('Voir', () => openPage(updater.page)),
          UpdatePhase.ready => ('Installer', () => _install(context)),
          UpdatePhase.idle || UpdatePhase.current || UpdatePhase.failed => ('Vérifier', () => updater.check(byHand: true)),
          _ => null,
        };
        final notes = updater.phase == UpdatePhase.current || updater.phase == UpdatePhase.idle ? const <String>[] : updater.release?.notes ?? const <String>[];
        return SettingsCard('Mise à jour', [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 4, 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: Row(children: [
                Expanded(child: Text(state, style: updater.phase == UpdatePhase.failed ? Da.text.copyWith(color: Da.alert) : Da.text)),
                if (action != null) SoftButton(action.$1, grow: false, onTap: action.$2),
              ]),
            ),
          ),
          if (updater.phase == UpdatePhase.downloading) Padding(padding: const EdgeInsets.fromLTRB(10, 4, 10, 10), child: ProgressBar(updater.progress)),
          for (final n in notes.take(5)) Padding(padding: const EdgeInsets.fromLTRB(10, 0, 10, 6), child: Text(n, style: Da.soft.copyWith(height: 1.4))),
          SwitchRow('Automatique', on: prefs.autoUpdate, onChanged: (v) async {
            await prefs.setFlag('maj_auto', v);
            if (v && !updater.busy && !updater.ready) unawaited(updater.check());
          }),
        ]);
      },
    );
  }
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

/// Durée du fondu : quelques valeurs, toutes visibles.
class _FadeRow extends StatelessWidget {
  const _FadeRow(this.now);

  final int now;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Fondu enchaîné', style: Da.text),
          const SizedBox(height: 10),
          Row(children: [
            for (final (i, s) in const [0, 3, 6, 12].indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: Choice(s == 0 ? 'Non' : '$s s', grow: true, on: now == s, onTap: () => context.prefs.set('fondu', '$s'))),
            ],
          ]),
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
  Widget build(BuildContext context) => ListenableBuilder(listenable: context.library, builder: _card);

  Widget _card(BuildContext context, Widget? _) {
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

/// Les deux clés gratuites d'AcoustID, qui reconnaît un morceau à l'oreille.
class KeysPage extends StatefulWidget {
  const KeysPage({super.key});

  static String state(Prefs prefs) {
    if ((prefs.acoustidKey ?? '').isEmpty || (prefs.acoustidUser ?? '').isEmpty) return 'À activer';
    return prefs.text('acoustid_refus') == null ? 'Activé' : 'Clé refusée';
  }

  @override
  State<KeysPage> createState() => _KeysPageState();
}

class _KeysPageState extends State<KeysPage> {
  late final _app = TextEditingController(text: context.prefs.acoustidKey), _user = TextEditingController(text: context.prefs.acoustidUser);

  @override
  void dispose() {
    _app.dispose();
    _user.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final prefs = context.prefs;
    String? value(TextEditingController c) => clean(c.text)?.replaceAll(' ', '');
    await prefs.set('acoustid_refus', null, quiet: true);
    await prefs.set('acoustid_appli', value(_app), quiet: true);
    await prefs.set('acoustid_utilisateur', value(_user), quiet: true);
    prefs.changed();
    if (mounted) unawaited(Navigator.of(context).maybePop());
  }

  Widget _field(String name, TextEditingController text, String page, {required bool refused}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LabeledField(name, text, secret: true),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: refused ? Padding(padding: const EdgeInsets.only(left: 16), child: Text('Clé refusée', style: Da.text.copyWith(color: Da.alert))) : const SizedBox.shrink()),
          SoftButton('Obtenir', grow: false, onTap: () => unawaited(openPage(page))),
        ]),
      ]);

  @override
  Widget build(BuildContext context) {
    final refused = context.prefs.text('acoustid_refus');
    return Frame(
      title: 'Reconnaître le son',
      child: SoftEdges(
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Surface(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Deux clés gratuites, à créer sur acoustid.org.', style: Da.text.copyWith(color: Da.w84)),
              const SizedBox(height: 14),
              _field("Clé de l'appli", _app, 'https://acoustid.org/new-application', refused: refused == 'appli'),
              const SizedBox(height: 10),
              _field('Clé personnelle', _user, 'https://acoustid.org/api-key', refused: refused == 'compte'),
            ]),
          ),
          const SizedBox(height: 14),
          WordButton('Enregistrer', kind: ButtonKind.main, onTap: _save),
        ]),
      ),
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
