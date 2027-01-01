/// Notification, écran verrouillé, casque, montre, Android Auto et touches
/// multimédia de Windows.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:audio_service/audio_service.dart';

import '../core/text.dart';
import '../data/database.dart';
import '../data/library.dart';
import '../data/mixes.dart';
import '../platform/android.dart';
import 'engine.dart';
import 'play_queue.dart';
import 'player.dart';

class MediaSession extends BaseAudioHandler with QueueHandler, SeekHandler {
  MediaSession(this.player) {
    player.addListener(_refresh);
    _refresh();
  }

  static const _favorite = 'favori', _shuffle = 'aleatoire';

  static Future<MediaSession> start(Player player) async {
    final session = await AudioService.init(
      builder: () => MediaSession(player),
      config: AudioServiceConfig(
        androidNotificationChannelId: Platform.isAndroid ? 'io.github.aarmad.fourmusic.lecture' : '4music',
        androidNotificationChannelName: 'Lecture',
        androidNotificationIcon: 'drawable/ic_notification',
        notificationColor: const Color(0xff183447),
        androidNotificationOngoing: true,
        artDownscaleWidth: 640,
        artDownscaleHeight: 640,
      ),
    );
    if (Platform.isAndroid) AndroidBridge.strictButtons();
    return session;
  }

  final Player player;
  Library get _library => player.library;
  String? _shown;
  List<int> _keys = const [];

  MediaItem _item(Track t, {String? id}) {
    final cover = _library.cover(t.cover);
    return MediaItem(
      id: id ?? t.id,
      title: t.title,
      artist: t.by,
      album: t.album,
      duration: t.duration,
      artUri: cover != null && cover.existsSync() ? Uri.file(cover.path) : null,
      playable: true,
    );
  }

  String? _drawn;

  /// Tient à jour le widget de l'écran d'accueil.
  void _widget(Track? t) {
    final now = t == null ? '' : '${t.title}|${t.by}|${t.cover}|${player.playing}';
    if (now == _drawn) return;
    _drawn = now;
    AndroidBridge.widget(title: t?.title, artist: t?.by, cover: t == null ? null : _library.cover(t.cover)?.path, playing: player.playing);
  }

  void _refresh() {
    final t = player.current;
    if (Platform.isAndroid) _widget(t);
    if (t == null) {
      if (_shown != null) {
        _shown = null;
        mediaItem.add(null);
        playbackState.add(PlaybackState());
      }
      return;
    }
    final now = '${t.id}|${t.title}|${t.artist}|${t.album}|${t.cover}|${player.duration.inSeconds}';
    if (now != _shown) {
      _shown = now;
      mediaItem.add(_item(t).copyWith(duration: player.duration));
    }
    if (Platform.isAndroid) {
      final items = player.queue.items;
      final keys = [for (final i in items) i.key];
      if (!_same(keys, _keys)) {
        _keys = keys;
        queue.add([for (final i in items) if (_library.track(i.trackId) case final x?) _item(x)]);
      }
    }
    final playing = player.playing;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        if (Platform.isAndroid)
          MediaControl.custom(
            androidIcon: t.isFavorite ? 'drawable/ic_favori_plein' : 'drawable/ic_favori',
            label: t.isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
            name: _favorite,
          ),
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.playPause,
        MediaAction.stop,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
        MediaAction.skipToQueueItem,
        MediaAction.setShuffleMode,
        MediaAction.setRepeatMode,
        MediaAction.playFromSearch,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: switch (player.engine.state) {
        EngineState.idle => AudioProcessingState.ready,
        EngineState.loading => AudioProcessingState.buffering,
        EngineState.ready || EngineState.ended => AudioProcessingState.ready,
      },
      playing: playing,
      updatePosition: player.position.value,
      queueIndex: player.queue.index < 0 ? null : player.queue.index,
      shuffleMode: player.queue.shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
      repeatMode: switch (player.queue.repeat) {
        Repeat.off => AudioServiceRepeatMode.none,
        Repeat.all => AudioServiceRepeatMode.all,
        Repeat.one => AudioServiceRepeatMode.one,
      },
    ));
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> skipToNext() => player.next();
  @override
  Future<void> skipToPrevious() => player.previous();

  @override
  Future<void> skipToQueueItem(int index) async {
    final items = player.queue.items;
    if (index >= 0 && index < items.length) await player.jump(items[index].key);
  }

  @override
  Future<void> stop() async {
    await player.pause();
    await super.stop();
  }

  /// Appli balayée des applis récentes : la musique continue si elle jouait.
  @override
  Future<void> onTaskRemoved() async {
    if (!player.playing) await stop();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if ((shuffleMode != AudioServiceShuffleMode.none) != player.queue.shuffle) player.toggleShuffle();
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async => player.setRepeat(switch (repeatMode) {
        AudioServiceRepeatMode.none => Repeat.off,
        AudioServiceRepeatMode.one => Repeat.one,
        _ => Repeat.all,
      });

  @override
  Future<Object?> customAction(String name, [Map<String, dynamic>? extras]) async {
    final t = player.current;
    if (name == _favorite && t != null) await _library.favorite([t.id], !t.isFavorite);
    if (name == _shuffle) player.toggleShuffle();
    return null;
  }

  // --- Parcours depuis la voiture, une montre ou l'assistant ------------------

  static const _roots = {'favoris': 'Favoris', 'mix': 'Mix', 'playlists': 'Playlists', 'albums': 'Albums', 'recents': 'Récents'};

  MediaItem _folder(String id, String title, {String? cover, String? subtitle}) {
    final file = _library.cover(cover);
    return MediaItem(
      id: id,
      title: title,
      artist: subtitle,
      playable: false,
      artUri: file != null && file.existsSync() ? Uri.file(file.path) : null,
    );
  }

  /// Morceaux d'un dossier du parcours, avec le nom à afficher.
  (String, List<Track>)? _list(String id) {
    final cut = id.indexOf(':');
    final kind = cut < 0 ? id : id.substring(0, cut), key = cut < 0 ? '' : id.substring(cut + 1);
    switch (kind) {
      case 'favoris':
        return ('Favoris', _library.favorites);
      case AudioService.recentRootId || 'recents':
        return ('Récents', _library.recent.take(100).toList());
      case 'mix' when key.isNotEmpty:
        for (final m in dailyMixes(_library)) {
          if (m.id == key) return (m.title, m.tracks);
        }
      case 'playlist':
        final p = _library.playlist(key);
        if (p != null) return (p.name, p.tracks);
      case 'album':
        final a = _library.album(key);
        if (a != null) return (a.title, a.tracks);
    }
    return null;
  }

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) async {
    if (parentMediaId == AudioService.browsableRootId) {
      return [for (final r in _roots.entries) _folder(r.key, r.value)];
    }
    switch (parentMediaId) {
      case 'mix':
        return [for (final m in dailyMixes(_library)) _folder('mix:${m.id}', m.title, cover: m.covers.firstOrNull, subtitle: m.subtitle)];
      case 'playlists':
        return [for (final p in _library.playlists) _folder('playlist:${p.id}', p.name, cover: p.covers.firstOrNull, subtitle: count(p.tracks.length, 'titre'))];
      case 'albums':
        return [for (final a in _library.albums) _folder('album:${a.key}', a.title, cover: a.cover, subtitle: a.artist)];
    }
    final list = _list(parentMediaId);
    return [for (final t in list?.$2 ?? const <Track>[]) _item(t, id: '$parentMediaId>${t.id}')];
  }

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async {
    final cut = mediaId.lastIndexOf('>');
    final list = _list(cut < 0 ? mediaId : mediaId.substring(0, cut));
    if (list == null || list.$2.isEmpty) return;
    final at = cut < 0 ? 0 : list.$2.indexWhere((t) => t.id == mediaId.substring(cut + 1));
    await player.playAll(list.$2, index: at < 0 ? 0 : at, origin: list.$1, shuffled: false);
  }

  /// « Mets … sur 4music ».
  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) async {
    final hits = _library.search(query);
    if (hits.isNotEmpty) return player.playAll(hits, index: 0, origin: 'Recherche', shuffled: false);
    if (query.trim().isEmpty) return player.playAll(_library.tracks, origin: 'Tous les titres', shuffled: true);
  }

  @override
  Future<List<MediaItem>> search(String query, [Map<String, dynamic>? extras]) async =>
      [for (final t in _library.search(query).take(50)) _item(t)];
}
