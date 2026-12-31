/// Demandes aux services en ligne : une à la fois par service, espacées comme
/// il le demande, et mises en pause dès qu'il dit être débordé.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Pas de réseau, ou service injoignable.
class Offline implements Exception {
  const Offline(this.cause);

  final Object cause;

  @override
  String toString() => 'Hors ligne : $cause';
}

/// Le service demande de patienter.
class Busy implements Exception {
  const Busy(this.wait, this.host);

  final Duration wait;
  final String host;

  @override
  String toString() => '$host débordé, à revoir dans ${wait.inSeconds} s';
}

class WebReply {
  WebReply(this.status, this.bytes);

  final int status;
  final Uint8List bytes;

  bool get ok => status == 200;

  /// Réponse JSON, ou `null` si elle est illisible.
  Object? get json {
    try {
      return jsonDecode(utf8.decode(bytes, allowMalformed: true));
    } on FormatException {
      return null;
    }
  }
}

class Web {
  Web(String version, {http.Client? client, this.pace = true})
      : agent = '4music/$version ( https://github.com/aarmad/4music )',
        _client = client ?? IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 15));

  /// Nom et adresse du projet, comme MusicBrainz et LRCLIB le demandent.
  final String agent;
  final http.Client _client;

  /// Faux seulement dans les essais, qui parlent à un faux service.
  final bool pace;

  /// Temps minimal entre deux demandes à un même service.
  static const _gaps = {
    'musicbrainz.org': Duration(milliseconds: 1100),
    'api.acoustid.org': Duration(milliseconds: 500),
    'coverartarchive.org': Duration(milliseconds: 1000),
    'lrclib.net': Duration(milliseconds: 800),
  };

  final Map<String, _Lane> _lanes = {};

  Future<WebReply> get(Uri url, {int limit = 4000000}) => _ask(() => http.Request('GET', url), url.host, limit);

  /// Envoi d'un formulaire, compressé comme AcoustID le préfère.
  Future<WebReply> post(Uri url, Map<String, String> fields, {Map<String, String> headers = const {}}) => _ask(() {
        final r = http.Request('POST', url)
          ..headers.addAll({...headers, 'Content-Type': 'application/x-www-form-urlencoded', 'Content-Encoding': 'gzip'})
          ..bodyBytes = gzip.encode(utf8.encode(Uri(queryParameters: fields).query));
        return r;
      }, url.host, 4000000);

  Future<WebReply> _ask(http.Request Function() make, String host, int limit) {
    final lane = _lanes[host] ??= _Lane();
    return lane.run(pace ? _gaps[host] ?? Duration.zero : Duration.zero, () async {
      final wait = lane.until.difference(DateTime.now());
      if (wait > Duration.zero) throw Busy(wait, host);
      final request = make()..headers['User-Agent'] = agent;
      final int status;
      final Map<String, String> headers;
      final body = BytesBuilder(copy: false);
      try {
        final reply = await _client.send(request).timeout(const Duration(seconds: 30));
        status = reply.statusCode;
        headers = reply.headers;
        await for (final part in reply.stream.timeout(const Duration(seconds: 30))) {
          body.add(part);
          if (body.length > limit) return WebReply(413, Uint8List(0));
        }
      } on TimeoutException catch (e) {
        throw Offline(e);
      } on IOException catch (e) {
        throw Offline(e);
      } on http.ClientException catch (e) {
        throw Offline(e);
      }
      if (status == 429 || status == 500 || status == 502 || status == 503 || status == 504) {
        // Chaque refus de suite double l'attente, sauf si le service la donne.
        lane.refusals++;
        final asked = int.tryParse(headers['retry-after'] ?? '');
        final seconds = asked != null && asked > 0 ? math.min(asked, 3600) : math.min(3 << math.min(lane.refusals, 9), 900);
        lane.until = DateTime.now().add(Duration(seconds: seconds));
        throw Busy(Duration(seconds: seconds), host);
      }
      lane.refusals = 0;
      return WebReply(status, body.takeBytes());
    });
  }

  void close() => _client.close();
}

/// File d'un service : les demandes s'y suivent, jamais deux à la fois.
class _Lane {
  Future<void> _last = Future.value();
  DateTime _started = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime until = DateTime.fromMillisecondsSinceEpoch(0);
  int refusals = 0;

  Future<T> run<T>(Duration gap, Future<T> Function() job) {
    final turn = Completer<void>();
    final before = _last;
    _last = turn.future;
    return () async {
      await before;
      try {
        final wait = gap - DateTime.now().difference(_started);
        if (wait > Duration.zero) await Future<void>.delayed(wait);
        _started = DateTime.now();
        return await job();
      } finally {
        turn.complete();
      }
    }();
  }
}
