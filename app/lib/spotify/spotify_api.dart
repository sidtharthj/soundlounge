/// Talks to the Spotify Web API. Every error leaves as an [AppFailure].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../source/source_http.dart';
import 'spotify_auth.dart';

/// What Spotify said when it refused. Found in [AppFailure.cause].
class SpotifyRefusal {
  const SpotifyRefusal(this.status, this.reason, this.message);
  final int status;
  final String reason, message;
  @override
  String toString() => '$status $reason $message';
}

class SpotifyApi {
  SpotifyApi(this._auth, this._client, {Uri? base, this.timeout = const Duration(seconds: 15), DateTime Function()? now})
      : _base = base ?? Uri.parse('https://api.spotify.com/v1'),
        _now = now ?? DateTime.now;

  final SpotifyAuth _auth;
  final http.Client _client;
  final Uri _base;
  final Duration timeout;
  final DateTime Function() _now;

  /// Nothing is sent before this moment, whoever asks: Spotify counts all requests together.
  DateTime? _restUntil;

  /// Null when Spotify has nothing to say (204).
  Future<Map<String, Object?>?> get(String path, [Map<String, String> query = const {}]) async {
    for (var last = false;; last = true) {
      try {
        return await _send('GET', path, query, null);
      } on AppFailure catch (e) {
        // One more try when Spotify itself stumbles.
        if (last || e.cause is! int || (e.cause! as int) < 500) rethrow;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<void> put(String path, {Map<String, String> query = const {}, Object? body}) => _send('PUT', path, query, body);

  Future<Map<String, Object?>?> _send(String method, String path, Map<String, String> query, Object? body) async {
    String? refused;
    while (true) {
      _checkRest();
      final token = await _auth.token(refused: refused);
      final request = http.Request(method, _base.replace(path: '${_base.path}$path', queryParameters: query.isEmpty ? null : query))
        ..headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        request
          ..headers['Content-Type'] = 'application/json'
          ..body = jsonEncode(body);
      }
      final http.Response r;
      try {
        r = await _client.send(request).then(http.Response.fromStream).timeout(timeout);
      } on Exception catch (e) {
        throw SourceHttp.errorFailure('Spotify', e);
      }
      if (r.statusCode == HttpStatus.unauthorized && refused == null) {
        refused = token;
        continue;
      }
      return _read(r, isGet: method == 'GET');
    }
  }

  void _checkRest() {
    final wait = _restUntil?.difference(_now());
    if (wait != null && wait > Duration.zero) throw RetryAfter.failure(wait);
  }

  Map<String, Object?>? _read(http.Response r, {required bool isGet}) {
    if (r.statusCode == 429) {
      final wait = RetryAfter.of(r);
      _restUntil = _now().add(wait);
      throw RetryAfter.failure(wait);
    }
    if (r.statusCode >= 500) throw SourceHttp.statusFailure('Spotify', r.statusCode);
    Object? j;
    // Commands may answer with something that is not JSON; it does not matter.
    if (r.bodyBytes.isNotEmpty) {
      try {
        j = jsonDecode(utf8.decode(r.bodyBytes));
      } on FormatException catch (e) {
        if (isGet && r.statusCode < 400) {
          throw AppFailure(FailureKind.unknown, 'Spotify sent an answer this app could not read.', e);
        }
      }
    }
    if (r.statusCode < 300) return j is Map<String, Object?> ? j : null;
    final error = j is Map ? j['error'] : null;
    throw _refusal(SpotifyRefusal(
      r.statusCode,
      '${error is Map ? error['reason'] ?? '' : ''}',
      '${error is Map ? error['message'] ?? '' : j is Map ? j['error_description'] ?? '' : r.body}',
    ));
  }

  static const refused = 'Spotify refused this request.';

  static AppFailure _refusal(SpotifyRefusal r) {
    final said = r.message.toLowerCase();
    if (r.reason == 'PREMIUM_REQUIRED' || said.contains('premium')) {
      return AppFailure(FailureKind.blocked, 'Spotify needs a Premium account for this.', r);
    }
    if (said.contains('not registered') || said.contains('developer dashboard')) {
      return AppFailure(
          FailureKind.blocked, 'Your Spotify app does not know this account. Add it under user management there.', r);
    }
    return switch (r.status) {
      401 => AppFailure(FailureKind.needsVerification, 'Spotify did not accept the sign-in. Sign in again.', r),
      403 when said.contains('scope') =>
        AppFailure(FailureKind.needsVerification, 'Spotify needs your permission again. Disconnect, then sign in.', r),
      403 => AppFailure(FailureKind.blocked, refused, r),
      404 => AppFailure(FailureKind.unavailable, 'Spotify could not find this.', r),
      _ => AppFailure(FailureKind.unknown, 'Spotify did not understand this request.', r),
    };
  }
}

/// A song as Spotify describes it. Null for podcasts, local files and songs that were withdrawn.
Track? spotifyTrack(Object? item) {
  if (item is! Map<String, Object?>) return null;
  final id = textOf(item['id']), title = textOf(item['name']);
  if (id == null || title == null || item['is_local'] == true || (item['type'] ?? 'track') != 'track') return null;
  final album = item['album'] is Map<String, Object?> ? item['album']! as Map<String, Object?> : const <String, Object?>{};
  final artists = [for (final a in objectsIn(item['artists'])) ?textOf(a['name'])].join(', ');
  final links = item['external_urls'];
  return Track(
    id: 'spotify:$id',
    title: title,
    artist: artists.isEmpty ? 'Unknown artist' : artists,
    duration: Duration(milliseconds: (item['duration_ms'] as num?)?.toInt() ?? 0),
    album: textOf(album['name']),
    artUrl: _cover(album['images']),
    link: (links is Map ? textOf(links['spotify']) : null) ?? 'https://open.spotify.com/track/$id',
  );
}

/// The smallest picture that is still sharp on the screen.
String? _cover(Object? images) {
  ({String url, num width})? best;
  for (final i in objectsIn(images)) {
    final url = textOf(i['url']), width = i['width'] is num ? i['width']! as num : 640;
    if (url == null) continue;
    final b = best;
    if (b == null || (b.width < 300 ? width > b.width : width >= 300 && width < b.width)) best = (url: url, width: width);
  }
  return best?.url;
}
