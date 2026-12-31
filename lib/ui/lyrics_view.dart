/// Paroles qui défilent ligne par ligne.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../lyrics/lrc.dart';
import 'basics.dart';
import 'da.dart';
import 'nav.dart';
import 'track_page.dart';

/// Charge les paroles du morceau en cours et les garde à jour.
class LyricsLoader extends StatefulWidget {
  const LyricsLoader({super.key, required this.track, required this.builder});

  final Track track;
  final Widget Function(BuildContext context, LyricsChoice? lyrics) builder;

  @override
  State<LyricsLoader> createState() => _LyricsLoaderState();
}

class _LyricsLoaderState extends State<LyricsLoader> {
  LyricsChoice? _lyrics;
  Library? _library;
  int _turn = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_library != null) return;
    _library = context.library..addListener(_changed);
    _load();
  }

  @override
  void didUpdateWidget(LyricsLoader old) {
    super.didUpdateWidget(old);
    if (old.track.id != widget.track.id) {
      _lyrics = null;
      _load();
    } else if (old.track.lyrics != widget.track.lyrics) {
      _load();
    }
  }

  @override
  void dispose() {
    _library?.removeListener(_changed);
    super.dispose();
  }

  void _changed() => _load();

  Future<void> _load() async {
    final turn = ++_turn;
    final found = await _library!.lyricsOf(widget.track.id);
    if (!mounted || turn != _turn) return;
    final old = _lyrics;
    // Rien de neuf : on garde les mêmes objets, donc le même défilement.
    if (old != null && old.source == found.source && old.state == found.state && _same(old.lyrics, found.lyrics)) return;
    setState(() => _lyrics = found);
  }

  static bool _same(Lyrics a, Lyrics b) {
    if (a.lines.length != b.lines.length || a.synced != b.synced) return false;
    for (var i = 0; i < a.lines.length; i++) {
      if (a.lines[i] != b.lines[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _lyrics);
}

class LyricsView extends StatelessWidget {
  const LyricsView({super.key, required this.track, this.size = 21, this.center = .42, this.quiet = false});

  final Track track;

  /// Taille de la ligne en cours.
  final double size;

  /// Hauteur où se tient la ligne en cours, en part de la zone.
  final double center;

  /// N'affiche rien quand il n'y a pas de paroles.
  final bool quiet;

  @override
  Widget build(BuildContext context) => LyricsLoader(
        track: track,
        builder: (context, found) {
          if (found == null) return const SizedBox.expand();
          return switch (found.state) {
            LyricsState.synced || LyricsState.draft when found.lyrics.synced => _Scroller(
                key: ValueKey(track.id),
                lyrics: found.lyrics,
                shift: Duration(milliseconds: track.offsetMs),
                size: size,
                center: center,
              ),
            LyricsState.none => quiet ? const SizedBox.expand() : _Missing(track),
            LyricsState.instrumental => quiet ? const SizedBox.expand() : const _Notice('Morceau instrumental'),
            _ => _Plain(track, found.lyrics, size: size),
          };
        },
      );
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(child: Text(text, textAlign: TextAlign.center, style: Da.section.copyWith(color: Da.w84)));
}

class _Missing extends StatelessWidget {
  const _Missing(this.track);

  final Track track;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: context.app.worker, builder: _text);

  Widget _text(BuildContext context, Widget? _) => FutureBuilder(
        future: context.library.tasksOf(track.id),
        builder: (context, tasks) {
          final open = tasks.data?.any((t) => t.kind == TaskKind.lyrics && t.state == TaskState.pending) ?? false;
          final looking = open && context.prefs.findLyrics;
          return LayoutBuilder(
            builder: (context, box) => Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(looking ? 'Paroles en recherche' : 'Pas de paroles', style: Da.section.copyWith(color: Da.w84)),
                if (box.maxHeight > 120) ...[
                  const SizedBox(height: 14),
                  WordButton('Ajouter', grow: false, height: 42, onTap: () => openSheet<void>(context, TrackPage(track.id))),
                ],
              ]),
            ),
          );
        },
      );
}

/// Texte connu, mais pas encore calé sur la musique.
class _Plain extends StatelessWidget {
  const _Plain(this.track, this.lyrics, {required this.size});

  final Track track;
  final Lyrics lyrics;
  final double size;

  @override
  Widget build(BuildContext context) => _Fade(
        child: ListView(padding: const EdgeInsets.fromLTRB(8, 26, 8, 60), children: [
          Text('Pas encore calées', style: Da.text.copyWith(color: Da.w76)),
          const SizedBox(height: 10),
          Text(lyrics.plainText, style: Da.text.copyWith(fontSize: size * .77, fontWeight: FontWeight.w600, height: 1.7)),
        ]),
      );
}

/// Fondu en haut et en bas de la zone.
class _Fade extends StatelessWidget {
  const _Fade({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xff000000), Color(0xff000000), Color(0x00000000)],
          stops: [0, .16, .8, 1],
        ).createShader(r),
        child: child,
      );
}

class _Scroller extends StatefulWidget {
  const _Scroller({super.key, required this.lyrics, required this.shift, required this.size, required this.center});

  final Lyrics lyrics;
  final Duration shift;
  final double size, center;

  @override
  State<_Scroller> createState() => _ScrollerState();
}

class _ScrollerState extends State<_Scroller> {
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<int> _now = ValueNotifier(-1);
  late final ValueNotifier<Duration> _position = context.player.position;
  List<double> _heights = const [], _tops = const [];
  double _width = 0, _zone = 0;
  Timer? _hold;
  bool _touched = false;

  /// La ligne commence à glisser un peu avant d'être chantée.
  static const _lead = Duration(milliseconds: 160);

  @override
  void initState() {
    super.initState();
    _position.addListener(_follow);
    _now.value = _index();
  }

  @override
  void didUpdateWidget(_Scroller old) {
    super.didUpdateWidget(old);
    if (old.lyrics != widget.lyrics || old.size != widget.size) _width = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  @override
  void dispose() {
    _position.removeListener(_follow);
    _hold?.cancel();
    _scroll.dispose();
    _now.dispose();
    super.dispose();
  }

  int _index() => widget.lyrics.indexAt(_position.value - widget.shift + _lead);

  void _follow() {
    if (!mounted) return;
    final i = _index();
    if (i == _now.value) return;
    final far = (i - _now.value).abs() > 6;
    _now.value = i;
    if (!_touched) _center(jump: far);
  }

  double _target(int i) {
    if (_tops.isEmpty) return 0;
    final k = math.max(0, i);
    // La marge du haut met déjà la ligne à sa place quand rien ne défile.
    return _tops[k] + _heights[k] / 2;
  }

  void _center({bool jump = false}) {
    if (!_scroll.hasClients) return;
    final to = math.min(_target(_now.value), _scroll.position.maxScrollExtent);
    if (jump || MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(to);
    } else {
      _scroll.animateTo(to, duration: Da.move, curve: Da.curve);
    }
  }

  /// On a fait défiler à la main : le suivi reprend après trois secondes.
  void _touch() {
    _touched = true;
    _hold?.cancel();
    _hold = Timer(const Duration(seconds: 3), () {
      _touched = false;
      if (mounted) _center();
    });
  }

  TextStyle get _style => Da.text.copyWith(fontSize: widget.size, fontWeight: FontWeight.w600, height: 1.3);

  void _measure(double width) {
    if (width == _width) return;
    _width = width;
    final painter = TextPainter(textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context));
    _heights = [
      for (final l in widget.lyrics.lines)
        math.max(
          widget.size * 2,
          (painter
                    ..text = TextSpan(text: l.text.isEmpty ? ' ' : l.text, style: _style)
                    ..layout(maxWidth: width - 16))
                  .height +
              widget.size * .7,
        ),
    ];
    painter.dispose();
    var y = 0.0;
    _tops = [for (final h in _heights) (y += h) - h];
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final before = _width;
        _measure(box.maxWidth);
        if (_zone != box.maxHeight || before != _width) {
          _zone = box.maxHeight;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_touched) _center(jump: true);
          });
        }
        final lines = widget.lyrics.lines;
        return _Fade(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is ScrollStartNotification && n.dragDetails != null) _touch();
              if (n is ScrollUpdateNotification && n.dragDetails != null) _touch();
              return true;
            },
            child: Listener(
              onPointerSignal: (_) => _touch(),
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                child: ListView.builder(
                  controller: _scroll,
                  // La première et la dernière ligne peuvent atteindre leur place.
                  padding: EdgeInsets.only(top: _zone * widget.center, bottom: _zone * (1 - widget.center)),
                  itemCount: lines.length,
                  itemExtentBuilder: (i, _) => i < _heights.length ? _heights[i] : null,
                  itemBuilder: (context, i) => ValueListenableBuilder(
                    valueListenable: _now,
                    builder: (context, now, _) => _Line(lines[i], now: i == now, style: _style, onTap: () {
                      _touched = false;
                      _hold?.cancel();
                      context.player.seek(lines[i].at + widget.shift);
                    }),
                  ),
                ),
              ),
            ),
          ),
        );
      });
}

class _Line extends StatelessWidget {
  const _Line(this.line, {required this.now, required this.style, required this.onTap});

  final LyricLine line;
  final bool now;
  final TextStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        selected: now,
        radius: 14,
        builder: (_, lit) => Align(
          alignment: Alignment.centerLeft,
          child: AnimatedScale(
            scale: now ? 1 : .77,
            alignment: Alignment.centerLeft,
            duration: Da.move,
            curve: Da.curve,
            child: AnimatedOpacity(
              opacity: now || lit ? 1 : .78,
              duration: Da.move,
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(line.text.isEmpty ? '· · ·' : line.text, style: style)),
            ),
          ),
        ),
      );
}
