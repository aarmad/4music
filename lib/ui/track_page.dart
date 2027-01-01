/// Fiche d'un morceau : corriger les infos, la pochette et les paroles.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../lyrics/lrc.dart';
import 'actions.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'lyrics_edit_page.dart';
import 'nav.dart';
import 'parts.dart';
import 'pick.dart';

/// Champs de la fiche, dans l'ordre. Les trois premiers sont toujours visibles.
const _fields = [
  (Field.title, 'Titre', 1),
  (Field.artist, 'Artiste', 0),
  (Field.album, 'Album', 0),
  (Field.albumArtist, 'Artiste de l\'album', 0),
  (Field.year, 'Année', 0),
  (Field.genre, 'Genre', 0),
  (Field.trackNo, 'Piste', 0),
  (Field.discNo, 'Disque', 0),
];

const _numbers = {Field.year, Field.trackNo, Field.discNo};

String? _valueOf(Track t, String field) => switch (field) {
      Field.title => t.title,
      Field.artist => t.artist,
      Field.album => t.album,
      Field.albumArtist => t.albumArtist,
      Field.year => t.year?.toString(),
      Field.genre => t.genre,
      Field.trackNo => t.trackNo?.toString(),
      Field.discNo => t.discNo?.toString(),
      _ => null,
    };

/// D'où viennent les paroles, en clair.
String lyricsOrigin(LyricsChoice c) {
  final from = switch (c.source) {
    LyricSource.user => 'Corrigées par toi',
    LyricSource.file => 'Fichier .lrc',
    LyricSource.embedded => 'Dans le fichier',
    LyricSource.lrclib => 'LRCLIB',
    LyricSource.aligned => 'Calées par le PC',
    LyricSource.whisper => 'Transcrites',
    _ => '',
  };
  return switch (c.state) {
    LyricsState.none => 'Aucune',
    LyricsState.instrumental => 'Instrumental',
    LyricsState.draft => '$from · à vérifier',
    LyricsState.synced => '$from · synchronisées',
    LyricsState.plain => '$from · pas calées',
  };
}

class TrackPage extends StatefulWidget {
  const TrackPage(this.id, {super.key});

  final String id;

  @override
  State<TrackPage> createState() => _TrackPageState();
}

class _TrackPageState extends State<TrackPage> {
  late final Track _start = context.library.track(widget.id)!;
  late final Map<String, TextEditingController> _texts = {for (final f in _fields) f.$1: TextEditingController(text: _valueOf(_start, f.$1) ?? '')};
  late int _offset = _start.offsetMs;
  late bool _all = _start.albumArtist != null || _start.year != null;
  Uint8List? _cover;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final library = context.library, nav = Navigator.of(context);
    final changes = <String, String?>{};
    for (final (field, _, _) in _fields) {
      final now = clean(_texts[field]!.text) ?? '', before = _valueOf(_start, field) ?? '';
      if (now == before) continue;
      if (field == Field.title && now.isEmpty) continue;
      if (_numbers.contains(field) && now.isNotEmpty && int.tryParse(now) == null) continue;
      changes[field] = now;
    }
    if (_offset != _start.offsetMs) changes[Field.offset] = '$_offset';
    if (_cover != null) {
      final name = await library.storeCover(_cover!, sha256.convert(_cover!).toString());
      if (name != null) changes[Field.cover] = name;
    }
    // Valider sans rien changer confirme une identification incertaine.
    if (changes.isNotEmpty || _start.toCheck) await library.edit([widget.id], changes);
    nav.pop();
  }

  Future<void> _pickCover() async {
    final data = await pickImage(context);
    if (data != null && mounted) setState(() => _cover = data);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: context.library,
        builder: (context, _) {
          final t = context.library.track(widget.id);
          if (t == null || t.isDeleted) return const Frame(title: 'Infos et paroles', child: EmptyState(icon: AppIcons.trash, text: 'À la corbeille'));
          return Frame(
            title: 'Infos et paroles',
            actions: [
              RoundButton(AppIcons.trash, label: 'Supprimer le morceau', onTap: () async {
                final nav = Navigator.of(context), library = context.library;
                await discardTracks(context, [t]);
                if (library.track(t.id)?.isDeleted ?? true) nav.pop();
              }),
            ],
            bottom: Row(children: [
              Expanded(child: WordButton('Enregistrer', kind: ButtonKind.main, busy: _saving, onTap: _save)),
              const SizedBox(width: 10),
              Expanded(child: WordButton('Annuler', onTap: () => Navigator.maybePop(context))),
            ]),
            child: SoftEdges(child: ListView(padding: const EdgeInsets.only(bottom: 14), children: [
              Row(children: [
                if (_cover == null)
                  Cover(t.cover, size: 124, label: 'Pochette de ${t.title}')
                else
                  ClipRRect(borderRadius: BorderRadius.circular(27.9), child: Image.memory(_cover!, width: 124, height: 124, fit: BoxFit.cover, gaplessPlayback: true)),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text([t.ext.toUpperCase(), if (t.bitrate != null && !t.isLossless) '${t.bitrate} kb/s', if (t.isLossless && t.sampleRate != null) '${_khz(t.sampleRate!)} kHz', bytes(t.size)].join(' · '),
                        style: Da.text.copyWith(color: Da.w86)),
                    Text(t.originalName, maxLines: 2, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.w86, height: 1.35)),
                    const SizedBox(height: 10),
                    WordButton('Changer la pochette', height: 42, grow: false, onTap: _pickCover),
                  ]),
                ),
              ]),
              const SizedBox(height: 18),
              if (t.toCheck) ...[
                Row(children: [
                  const SizedBox(width: 8),
                  const AppIcon(AppIcons.alert, size: 20, color: Da.alert),
                  const SizedBox(width: 9),
                  Expanded(child: Text('Infos trouvées, à vérifier', style: Da.text)),
                ]),
                const SizedBox(height: 12),
              ],
              Surface(
                padding: const EdgeInsets.all(14),
                child: Column(children: [
                  for (final (i, (field, label, _)) in _fields.indexed)
                    if (i < 3 || _all) ...[
                      if (i > 0) const SizedBox(height: 8),
                      LabeledField(label, _texts[field]!, digits: _numbers.contains(field)),
                    ],
                  if (!_all) ...[const SizedBox(height: 10), SoftButton('Plus de champs', onTap: () => setState(() => _all = true))],
                ]),
              ),
              const SizedBox(height: 12),
              LyricsLoaderCard(t, offset: _offset, onOffset: (v) => setState(() => _offset = v)),
            ])),
          );
        },
      );

  static String _khz(int rate) {
    final v = rate / 1000;
    return v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1).replaceAll('.', ',');
  }
}

/// Libellé à gauche, valeur à droite.
class LabeledField extends StatelessWidget {
  const LabeledField(this.label, this.text, {super.key, this.digits = false, this.hint, this.secret = false});

  final String label;
  final TextEditingController text;
  final bool digits, secret;
  final String? hint;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 46),
        decoration: BoxDecoration(color: Da.w10, borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Container(
            width: label.length > 9 ? 158 : 74,
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: Da.text.copyWith(color: Da.w76))),
          ),
          Expanded(
            child: Semantics(
              label: label,
              child: TextField(
                controller: text,
                obscureText: secret,
                keyboardType: digits ? TextInputType.number : null,
                textCapitalization: digits ? TextCapitalization.none : TextCapitalization.sentences,
                style: Da.text,
                cursorColor: Da.accent,
                decoration: InputDecoration(isCollapsed: true, border: InputBorder.none, contentPadding: const EdgeInsets.symmetric(vertical: 12), hintText: hint, hintStyle: Da.soft),
              ),
            ),
          ),
          const SizedBox(width: 16),
        ]),
      );
}

/// Bouton discret, à l'intérieur d'une carte.
class SoftButton extends StatelessWidget {
  const SoftButton(this.text, {super.key, required this.onTap, this.icon, this.grow = true});

  final String text;
  final VoidCallback? onTap;
  final AppIcons? icon;
  final bool grow;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        radius: 19,
        builder: (_, lit) => AnimatedContainer(
          duration: Da.fast,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 15),
          decoration: BoxDecoration(color: lit ? Da.w20 : Da.w10, borderRadius: BorderRadius.circular(19)),
          child: Row(mainAxisSize: grow ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null) ...[AppIcon(icon!, size: 19), const SizedBox(width: 8)],
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: onTap == null ? Da.w68 : null))),
          ]),
        ),
      );
}

/// Paroles de la fiche : décalage, aperçu et correction du texte.
class LyricsLoaderCard extends StatefulWidget {
  const LyricsLoaderCard(this.track, {super.key, required this.offset, required this.onOffset});

  final Track track;
  final int offset;
  final ValueChanged<int> onOffset;

  @override
  State<LyricsLoaderCard> createState() => _LyricsLoaderCardState();
}

class _LyricsLoaderCardState extends State<LyricsLoaderCard> {
  LyricsChoice? _found;
  LyricsState? _for;

  void _load() {
    if (_for == widget.track.lyrics && _found != null) return;
    _for = widget.track.lyrics;
    context.library.lyricsOf(widget.track.id).then((c) {
      if (mounted) setState(() => _found = c);
    });
  }

  Future<void> _edit() async {
    await openSheet<void>(context, LyricsEditPage(widget.track.id));
    _for = null;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _load();
    final c = _found, offset = widget.offset;
    final synced = c != null && c.lyrics.synced;
    return Surface(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('Paroles', style: Da.bold.copyWith(color: Da.w84)),
          const SizedBox(width: 14),
          Expanded(child: Text(c == null ? '' : lyricsOrigin(c), textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: Da.text.copyWith(color: Da.w76))),
        ]),
        if (synced) ...[
          const SizedBox(height: 7),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Expanded(child: Text('${offset < 0 ? '−' : (offset > 0 ? '+' : '')}${(offset.abs() / 1000).toStringAsFixed(1).replaceAll('.', ',')} s', style: Da.section.copyWith(fontSize: 24, height: 1.2, fontFeatures: const [FontFeature.tabularFigures()]))),
            Text(offset == 0 ? 'Pas de décalage' : (offset < 0 ? 'Plus tôt' : 'Plus tard'), style: Da.text.copyWith(color: Da.w76)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            _Step(AppIcons.minus, 'Plus tôt de 0,1 seconde', () => widget.onOffset(offset - 100)),
            const SizedBox(width: 10),
            Expanded(child: _ShiftBar(offset, widget.onOffset)),
            const SizedBox(width: 10),
            _Step(AppIcons.plus, 'Plus tard de 0,1 seconde', () => widget.onOffset(offset + 100)),
          ]),
          const SizedBox(height: 14),
          _Preview(widget.track, c.lyrics, offset),
        ],
        const SizedBox(height: 10),
        SoftButton(c == null || c.lyrics.isEmpty ? 'Ajouter des paroles' : 'Corriger le texte', onTap: _edit),
      ]),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.icon, this.label, this.onTap);

  final AppIcons icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        tooltip: label,
        radius: 21,
        builder: (_, lit) => AnimatedContainer(
          duration: Da.fast,
          width: 42,
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: lit ? Da.w20 : Da.w10, shape: BoxShape.circle),
          child: AppIcon(icon),
        ),
      );
}

/// Curseur de −3 à +3 secondes, rempli à partir du milieu.
class _ShiftBar extends StatelessWidget {
  const _ShiftBar(this.offset, this.onChanged);

  final int offset;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    void to(double x, double w) => onChanged((((x - 12) / (w - 24)).clamp(0.0, 1.0) * 60 - 30).round() * 100);
    return Semantics(
      slider: true,
      label: 'Décalage des paroles',
      value: '${offset / 1000} s',
      increasedValue: '${(offset + 100) / 1000} s',
      decreasedValue: '${(offset - 100) / 1000} s',
      onIncrease: () => onChanged(offset + 100),
      onDecrease: () => onChanged(offset - 100),
      child: LayoutBuilder(
        builder: (_, box) => MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => to(d.localPosition.dx, box.maxWidth),
            onHorizontalDragUpdate: (d) => to(d.localPosition.dx, box.maxWidth),
            child: SizedBox(height: 24, child: CustomPaint(painter: _ShiftPainter((offset / 3000).clamp(-1.0, 1.0)))),
          ),
        ),
      ),
    );
  }
}

class _ShiftPainter extends CustomPainter {
  const _ShiftPainter(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 8, size.width, 8), const Radius.circular(4)), Paint()..color = Da.w20);
    final mid = size.width / 2, x = mid + (mid - 12) * value;
    canvas.drawRect(Rect.fromPoints(Offset(mid, 8), Offset(x, 16)), Paint()..color = Da.accent);
    canvas.drawCircle(Offset(x, 12), 12, Paint()..color = Da.ink);
  }

  @override
  bool shouldRepaint(_ShiftPainter old) => old.value != value;
}

/// Trois lignes et leurs instants. Elles suivent la musique si c'est ce
/// morceau qui joue, pour régler le décalage à l'oreille.
class _Preview extends StatelessWidget {
  const _Preview(this.track, this.lyrics, this.offset);

  final Track track;
  final Lyrics lyrics;
  final int offset;

  @override
  Widget build(BuildContext context) {
    final player = context.player, live = player.current?.id == track.id;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(color: Da.white(.07), borderRadius: BorderRadius.circular(14)),
      child: ValueListenableBuilder(
        valueListenable: player.position,
        builder: (context, at, _) {
          final lines = lyrics.lines.where((l) => l.text.isNotEmpty).toList();
          final shift = Duration(milliseconds: offset);
          var now = -1;
          if (live) {
            for (var i = 0; i < lines.length && lines[i].at + shift <= at; i++) {
              now = i;
            }
          }
          final from = (now - 1).clamp(0, lines.length > 3 ? lines.length - 3 : 0);
          return Column(children: [
            for (final (i, l) in lines.indexed.skip(from).take(3))
              SizedBox(
                height: 30,
                child: Row(children: [
                  SizedBox(width: 48, child: Text(clock(l.at + shift), style: Da.text.copyWith(color: Da.w76, fontFeatures: const [FontFeature.tabularFigures()]))),
                  const SizedBox(width: 14),
                  Expanded(child: Text(l.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: i == now ? Da.bold.copyWith(color: Da.accent) : Da.text)),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}

/// Corrige plusieurs morceaux d'un coup : un champ laissé vide ne change rien.
class ManyPage extends StatefulWidget {
  const ManyPage(this.ids, {super.key});

  final List<String> ids;

  @override
  State<ManyPage> createState() => _ManyPageState();
}

class _ManyPageState extends State<ManyPage> {
  static const _shared = [
    (Field.artist, 'Artiste'),
    (Field.album, 'Album'),
    (Field.albumArtist, 'Artiste de l\'album'),
    (Field.year, 'Année'),
    (Field.genre, 'Genre'),
  ];
  late final List<Track> _tracks = context.library.pick(widget.ids);
  late final Map<String, TextEditingController> _texts = {for (final f in _shared) f.$1: TextEditingController(text: _common(f.$1) ?? '')};
  Uint8List? _cover;
  bool _saving = false;

  /// Valeur partagée par tous, ou rien.
  String? _common(String field) {
    final all = {for (final t in _tracks) _valueOf(t, field)};
    return all.length == 1 ? all.single : null;
  }

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final library = context.library, nav = Navigator.of(context);
    final changes = <String, String?>{};
    for (final (field, _) in _shared) {
      final now = clean(_texts[field]!.text);
      if (now == null || now == _common(field) || (_numbers.contains(field) && int.tryParse(now) == null)) continue;
      changes[field] = now;
    }
    if (_cover != null) {
      final name = await library.storeCover(_cover!, sha256.convert(_cover!).toString());
      if (name != null) changes[Field.cover] = name;
    }
    if (changes.isNotEmpty) await library.edit(widget.ids, changes);
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final covers = {for (final t in _tracks) ?t.cover}.take(4).toList();
    return Frame(
      title: count(_tracks.length, 'titre'),
      bottom: Row(children: [
        Expanded(child: WordButton('Enregistrer', kind: ButtonKind.main, busy: _saving, onTap: _save)),
        const SizedBox(width: 10),
        Expanded(child: WordButton('Annuler', onTap: () => Navigator.maybePop(context))),
      ]),
      child: SoftEdges(child: ListView(children: [
        Row(children: [
          if (_cover == null) Mosaic(covers, size: 124) else ClipRRect(borderRadius: BorderRadius.circular(27.9), child: Image.memory(_cover!, width: 124, height: 124, fit: BoxFit.cover)),
          const SizedBox(width: 18),
          Flexible(
            child: WordButton('Changer la pochette', height: 42, grow: false, onTap: () async {
              final data = await pickImage(context);
              if (data != null && mounted) setState(() => _cover = data);
            }),
          ),
        ]),
        const SizedBox(height: 18),
        Surface(
          padding: const EdgeInsets.all(14),
          child: Column(children: [
            for (final (i, (field, label)) in _shared.indexed) ...[
              if (i > 0) const SizedBox(height: 8),
              LabeledField(label, _texts[field]!, digits: _numbers.contains(field), hint: _common(field) == null ? 'Inchangé' : null),
            ],
          ]),
        ),
      ])),
    );
  }
}
