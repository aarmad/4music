/// Correction du texte des paroles, et calage à la main.
library;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../lyrics/lrc.dart';
import 'basics.dart';
import 'da.dart';
import 'icons.dart';
import 'nav.dart';
import 'parts.dart';
import 'pick.dart';
import 'player_page.dart';

class LyricsEditPage extends StatefulWidget {
  const LyricsEditPage(this.id, {super.key});

  final String id;

  @override
  State<LyricsEditPage> createState() => _LyricsEditPageState();
}

class _LyricsEditPageState extends State<LyricsEditPage> {
  final TextEditingController _text = TextEditingController();
  String _before = '', _source = '';
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    context.library.lyricsOf(widget.id).then((c) {
      if (!mounted) return;
      setState(() {
        _text.text = _before = c.lyrics.encode();
        _source = c.source ?? '';
        _ready = true;
      });
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final nav = Navigator.of(context);
    if (_text.text.trim() != _before.trim()) await context.library.setLyrics(widget.id, LyricSource.user, _text.text.trim());
    nav.pop();
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Paroles',
        actions: [Builder(builder: (context) => RoundButton(AppIcons.more, label: 'Plus', onTap: () => _more(context)))],
        bottom: Row(children: [
          Expanded(child: WordButton('Enregistrer', kind: ButtonKind.main, onTap: _ready ? _save : null)),
          const SizedBox(width: 10),
          Expanded(child: WordButton('Caler', icon: AppIcons.clock, onTap: _ready ? _sync : null)),
        ]),
        child: Surface(
          padding: const EdgeInsets.fromLTRB(18, 6, 10, 6),
          child: TextField(
            controller: _text,
            expands: true,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            style: Da.text.copyWith(height: 1.7),
            cursorColor: Da.accent,
            decoration: InputDecoration(
              border: InputBorder.none,
              hintText: _ready ? 'Colle ou écris les paroles' : '',
              hintStyle: Da.soft.copyWith(height: 1.7),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
      );

  void _more(BuildContext context) {
    final library = context.library, id = widget.id;
    showActions(context, at: menuSpot(context), [
      MenuItem(AppIcons.folder, 'Ouvrir un .lrc', () async {
        final text = await pickLyrics(context);
        if (text != null && mounted) setState(() => _text.text = parseLyrics(text).encode());
      }),
      MenuItem(AppIcons.search, 'Chercher encore', () async {
        final nav = Navigator.of(context);
        await library.removeLyrics(id, LyricSource.user);
        await library.schedule([id], {TaskKind.lyrics});
        nav.pop();
      }),
      if (_source == LyricSource.user)
        MenuItem(AppIcons.restore, "Revenir à l'original", () async {
          final nav = Navigator.of(context);
          await library.removeLyrics(id, LyricSource.user);
          nav.pop();
        }),
      MenuItem(AppIcons.trash, 'Tout effacer', () => setState(() => _text.text = ''), danger: true),
    ]);
  }

  Future<void> _sync() async {
    final lines = [for (final l in parseLyrics(_text.text).lines) if (l.text.isNotEmpty) l.text];
    if (lines.isEmpty) return Toast.show(context, "Écris d'abord les paroles");
    final done = await openSheet<String>(context, SyncPage(widget.id, lines));
    if (done != null && mounted) setState(() => _text.text = done);
  }
}

/// Calage à la main : on touche l'écran au début de chaque ligne.
class SyncPage extends StatefulWidget {
  const SyncPage(this.id, this.lines, {super.key});

  final String id;
  final List<String> lines;

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final List<Duration> _at = [];
  final ScrollController _scroll = ScrollController();

  /// Le doigt arrive un peu après la voix.
  static const _reflex = Duration(milliseconds: 150);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _restart());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _restart() async {
    final player = context.player, t = context.library.track(widget.id);
    if (t == null) return;
    setState(_at.clear);
    if (player.current?.id != t.id) {
      await player.playAll([t], index: 0, origin: t.title, shuffled: false);
    } else {
      await player.seek(Duration.zero);
      if (!player.playing) await player.play();
    }
  }

  void _mark() {
    if (_at.length >= widget.lines.length) return;
    final now = context.player.position.value - _reflex;
    setState(() => _at.add(now.isNegative ? Duration.zero : now));
    _follow();
  }

  /// Annule la dernière ligne et recule un peu la musique.
  void _undo() {
    if (_at.isEmpty) return;
    final last = _at.removeLast();
    setState(() {});
    context.player.seek(last - const Duration(seconds: 3));
    _follow();
  }

  void _follow() {
    if (_scroll.hasClients) {
      _scroll.animateTo((_at.length * 42.0 - 84).clamp(0.0, _scroll.position.maxScrollExtent), duration: Da.move, curve: Da.curve);
    }
  }

  void _finish() => Navigator.pop(context, [for (final (i, l) in widget.lines.indexed) if (i < _at.length) '${stamp(_at[i])}$l'].join('\n'));

  @override
  Widget build(BuildContext context) {
    final over = _at.length >= widget.lines.length;
    return Frame(
      title: 'Caler les paroles',
      actions: [
        RoundButton(AppIcons.restore, label: 'Annuler la dernière', onTap: _at.isEmpty ? null : _undo),
        ListenableBuilder(
          listenable: context.player,
          builder: (context, _) => RoundButton(context.player.playing ? AppIcons.pause : AppIcons.play, label: 'Lecture', onTap: context.player.toggle),
        ),
      ],
      bottom: Column(mainAxisSize: MainAxisSize.min, children: [
        const TimeBar(),
        const SizedBox(height: 12),
        SizedBox(
          height: 96,
          child: over
              ? Center(child: WordButton('Terminé', kind: ButtonKind.main, onTap: _finish))
              : Tap(
                  onTap: _mark,
                  autofocus: true,
                  radius: 34,
                  label: 'Début de la ligne',
                  builder: (_, lit) => Container(
                    alignment: Alignment.center,
                    foregroundDecoration: BoxDecoration(color: lit ? const Color(0x1f000000) : null, borderRadius: BorderRadius.circular(34)),
                    decoration: BoxDecoration(gradient: Da.go, borderRadius: BorderRadius.circular(34)),
                    child: Text('Début de la ligne', style: Da.section.copyWith(color: Da.on)),
                  ),
                ),
        ),
      ]),
      child: Surface(
        child: SoftEdges(child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 18),
          itemExtent: 42,
          itemCount: widget.lines.length,
          itemBuilder: (_, i) {
            final done = i < _at.length, next = i == _at.length;
            return Row(children: [
              SizedBox(width: 54, child: Text(done ? clock(_at[i]) : '', style: Da.time)),
              Expanded(
                child: Text(widget.lines[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: next ? Da.section.copyWith(color: Da.accent) : Da.text.copyWith(color: done ? Da.w68 : Da.ink)),
              ),
            ]);
          },
        )),
      ),
    );
  }
}
