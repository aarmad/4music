/// Écoutes : temps, titres et artistes préférés, puis l'historique.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../data/mixes.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'detail_page.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'track_list.dart';

/// Page de la zone principale avec un titre et un bouton de retour.
class InnerPage extends StatelessWidget {
  const InnerPage({super.key, required this.title, required this.child, this.actions = const []});

  final String title;
  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final wide = Da.isWide(context), edge = wide ? 24.0 : 14.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(edge, (wide ? 14 : MediaQuery.paddingOf(context).top + 14), edge, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          RoundButton(AppIcons.back, label: 'Retour', onTap: () => Navigator.maybePop(context)),
          const SizedBox(width: 14),
          Expanded(child: Semantics(header: true, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.panelTitle))),
          for (final a in actions) ...[const SizedBox(width: 8), a],
        ]),
        const SizedBox(height: 18),
        Expanded(child: child),
      ]),
    );
  }
}

enum _Period {
  week('7 jours', 7),
  month('30 jours', 30),
  year('12 mois', 365);

  const _Period(this.label, this.days);

  final String label;
  final int days;
}

class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  _Period _period = _Period.week;
  Listening? _data;
  int _turn = 0;
  Library? _library;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_library != null) return;
    _library = context.library..addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _library?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final turn = ++_turn, now = DateTime.now();
    final to = DateTime(now.year, now.month, now.day + 1);
    final from = DateTime(now.year, now.month, now.day + 1 - _period.days);
    final data = await listening(_library!, from, to);
    if (mounted && turn == _turn) setState(() => _data = data);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return InnerPage(
      title: 'Écoutes',
      actions: [RoundButton(AppIcons.clock, label: 'Historique', onTap: () => context.nav.push(const HistoryPage()))],
      child: SoftEdges(child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Row(children: [
          for (final p in _Period.values) ...[
            Choice(p.label, on: p == _period, onTap: () {
              setState(() => _period = p);
              _load();
            }),
            const SizedBox(width: 8),
          ],
        ]),
        const SizedBox(height: 14),
        if (d != null && d.plays == 0)
          const Padding(padding: EdgeInsets.only(top: 40), child: EmptyState(icon: AppIcons.chart, text: "Pas encore d'écoute"))
        else if (d != null) ...[
          Surface(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Temps passé', style: Da.bold.copyWith(color: Da.w84)),
              const SizedBox(height: 5),
              Text(span(d.time), style: Da.title.copyWith(shadows: const [])),
              Text(count(d.plays, 'écoute'), style: Da.text.copyWith(color: Da.w76)),
              const SizedBox(height: 16),
              SizedBox(height: 120, child: DayBars(d.perDay, monthly: _period == _Period.year)),
            ]),
          ),
          if (d.artists.isNotEmpty) ...[
            const _Title('Artistes'),
            _Podium([for (final a in d.artists.take(12)) (a.item.name, a.plays, Cover(a.item.cover, size: 104, icon: AppIcons.artist), () => context.nav.push(DetailPage.artist(a.item.name)))]),
          ],
          if (d.albums.isNotEmpty) ...[
            const _Title('Albums'),
            _Podium([for (final a in d.albums.take(12)) (a.item.title, a.plays, Cover(a.item.cover, size: 104, icon: AppIcons.disc), () => context.nav.push(DetailPage.album(a.item.key)))]),
          ],
          const _Title('Titres'),
          Container(
            decoration: listDecoration,
            padding: const EdgeInsets.all(8),
            child: Column(children: [
              for (final (i, r) in d.tracks.take(30).indexed)
                TrackRow(
                  r.item,
                  count: r.plays,
                  onTap: () => context.player.playAll([for (final x in d.tracks.take(30)) x.item], index: i, origin: 'Plus écoutés', shuffled: false),
                  onMenu: (at) => showTrackMenu(context, [r.item], at: at),
                ),
            ]),
          ),
        ],
      ])),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(8, 24, 8, 12), child: Text(text, style: Da.section));
}

class _Podium extends StatelessWidget {
  const _Podium(this.items);

  final List<(String, int, Widget, VoidCallback)> items;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 108 + GroupTile.below(context),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (_, i) {
            final (name, plays, image, open) = items[i];
            return SizedBox(width: 104, child: GroupTile(name: name, detail: count(plays, 'écoute'), image: image, onTap: open, size: 104));
          },
        ),
      );
}

/// Barres par jour, ou par mois sur un an. On touche une barre pour lire sa
/// valeur.
class DayBars extends StatefulWidget {
  const DayBars(this.days, {super.key, this.monthly = false, this.labels = true});

  final List<Duration> days;
  final bool monthly, labels;

  @override
  State<DayBars> createState() => _DayBarsState();
}

class _DayBarsState extends State<DayBars> {
  int? _on;

  /// Valeurs et noms des barres, la dernière étant aujourd'hui.
  List<(String, Duration)> _bars() {
    final now = DateTime.now(), n = widget.days.length;
    DateTime day(int i) => DateTime(now.year, now.month, now.day - (n - 1 - i));
    if (widget.monthly) {
      final months = <(int, int), Duration>{};
      for (var i = 0; i < n; i++) {
        final d = day(i);
        months[(d.year, d.month)] = (months[(d.year, d.month)] ?? Duration.zero) + widget.days[i];
      }
      return [for (final e in months.entries) (monthName(DateTime(e.key.$1, e.key.$2), now), e.value)];
    }
    return [for (var i = 0; i < n; i++) (i == n - 1 ? "aujourd'hui" : ago(day(i), now), widget.days[i])];
  }

  @override
  Widget build(BuildContext context) {
    final bars = _bars();
    final top = bars.fold(1, (m, b) => math.max(m, b.$2.inSeconds));
    final shown = _on == null || _on! >= bars.length ? null : bars[_on!];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          final step = box.maxWidth / bars.length;
          void pick(double x) => setState(() => _on = (x / step).floor().clamp(0, bars.length - 1));
          return MouseRegion(
            onHover: (e) => pick(e.localPosition.dx),
            onExit: (_) => setState(() => _on = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => pick(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final (i, b) in bars.indexed)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: math.min(5, step * .14)),
                      child: Semantics(
                        label: '${b.$1}, ${span(b.$2)}',
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 44),
                            child: AnimatedContainer(
                              duration: Da.move,
                              curve: Da.curve,
                              height: math.max(4, box.maxHeight * b.$2.inSeconds / top),
                              decoration: BoxDecoration(color: b.$2 == Duration.zero ? Da.w20 : (_on == i ? Da.ink : Da.accent), borderRadius: BorderRadius.circular(math.min(6, step * .3))),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
          );
        }),
      ),
      if (widget.labels) ...[
        const SizedBox(height: 8),
        Text(shown == null ? '${upperFirst(bars.first.$1)} – ${bars.last.$1}' : '${upperFirst(shown.$1)} · ${span(shown.$2)}', style: Da.text.copyWith(color: Da.w76)),
      ],
    ]);
  }
}

/// Ce qui a été écouté, jour par jour.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<Play>? _plays;
  Library? _library;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_library != null) return;
    _library = context.library..addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _library?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final rows = await _library!.history(limit: 500);
    if (mounted) setState(() => _plays = rows);
  }

  static String _day(DateTime d, DateTime now) {
    final label = ago(DateTime(d.year, d.month, d.day, 12), DateTime(now.year, now.month, now.day, 12));
    return d.year == now.year && d.month == now.month && d.day == now.day ? "Aujourd'hui" : upperFirst(label);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), library = context.library;
    // Têtes de jour et morceaux, à plat dans une seule liste.
    final rows = <Object>[];
    String? last;
    for (final p in _plays ?? const <Play>[]) {
      final t = library.track(p.trackId);
      if (t == null || t.isDeleted) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(p.at), day = _day(at, now);
      if (day != last) rows.add(last = day);
      rows.add((t, '${at.hour}:${at.minute.toString().padLeft(2, '0')}'));
    }
    return InnerPage(
      title: 'Historique',
      actions: [
        if (rows.isNotEmpty)
          RoundButton(AppIcons.trash, label: "Effacer l'historique", onTap: () async {
            final ok = await confirm(context, title: "Effacer l'historique ?", text: 'Le nombre d\'écoutes et les statistiques repartent de zéro.', yes: 'Effacer');
            if (ok) await library.clearHistory();
          }),
      ],
      child: _plays == null
          ? const SizedBox.shrink()
          : rows.isEmpty
              ? const EmptyState(icon: AppIcons.clock, text: "Pas encore d'écoute")
              : Surface(
                  child: SoftEdges(child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                    itemCount: rows.length,
                    itemBuilder: (context, i) => switch (rows[i]) {
                      final String day => Padding(padding: EdgeInsets.fromLTRB(10, i == 0 ? 6 : 18, 10, 8), child: Text(day, style: Da.section)),
                      (final Track t, final String hour) => TrackRow(
                          t,
                          subtitle: '${t.by} · $hour',
                          onTap: () => context.player.playAll([t], index: 0, origin: 'Historique', shuffled: false),
                          onMenu: (at) => showTrackMenu(context, [t], at: at),
                        ),
                      _ => const SizedBox.shrink(),
                    },
                  )),
                ),
    );
  }
}
