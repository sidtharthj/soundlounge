/// A small Spotify on this computer: the sign-in, the tokens and the lists, with invented songs.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/spotify/secrets.dart';

const clientId = '0123456789abcdef0123456789abcdef';

class MemorySecrets implements Secrets {
  final Map<String, String> all = {};
  bool locked = false;
  @override
  Future<String?> read(String name) async =>
      locked ? throw const AppFailure(FailureKind.storage, 'The secure storage is locked.') : all[name];
  @override
  Future<void> write(String name, String value) async => all[name] = value;
  @override
  Future<void> delete(String name) async => all.remove(name);
}

Map<String, Object?> songJson(String id, {String? name, String type = 'track', bool local = false, int ms = 200000}) => {
      'id': local ? null : id,
      'name': name ?? 'Song $id',
      'type': type,
      'is_local': local,
      'duration_ms': ms,
      'artists': [
        {'name': 'Marlo Finch'},
        {'name': 'Oona Vale'},
      ],
      'album': {
        'name': 'Album of $id',
        'images': [
          {'url': 'https://i.scdn.co/image/$id-640', 'width': 640},
          {'url': 'https://i.scdn.co/image/$id-300', 'width': 300},
          {'url': 'https://i.scdn.co/image/$id-64', 'width': 64},
        ],
      },
      'external_urls': {'spotify': 'https://open.spotify.com/track/$id'},
    };

class FakeList {
  FakeList(this.id, this.songs, {this.owner = 'me', this.collaborative = false, this.snapshot = 's1', this.closed = false});
  final String id, owner;
  List<Map<String, Object?>?> songs;
  final bool collaborative;

  /// Answers 403 although it looked open.
  final bool closed;
  String snapshot;
}

typedef Answer = ({int status, Object? body, Map<String, String> headers});
Answer answer(int status, [Object? body, Map<String, String> headers = const {}]) =>
    (status: status, body: body, headers: headers);

class FakeSpotify {
  late final HttpServer _server;
  Uri get accounts => Uri.parse('http://127.0.0.1:${_server.port}');
  Uri get api => accounts.replace(path: '/v1');

  String user = 'me';
  List<Map<String, Object?>?> liked = [];
  List<Map<String, Object?>?> recent = [];
  List<FakeList> lists = [];

  /// The older name of the field that holds a song.
  bool oldNames = false;

  final List<String> asked = [];
  final List<Map<String, String>> tokenForms = [];
  int _issued = 0;
  String access = '', refresh = '';

  /// Looked at before anything else. Null lets the request through.
  Answer? Function(String path, Map<String, String> query)? before;
  Answer? Function(Map<String, String> form)? beforeToken;

  /// Drops the connection without an answer.
  bool offline = false;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((r) async {
      if (offline) {
        (await r.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      final body = await utf8.decodeStream(r);
      final a = r.uri.path == '/api/token' ? _token(Uri.splitQueryString(body)) : _api(r);
      r.response.statusCode = a.status;
      a.headers.forEach(r.response.headers.set);
      if (a.body != null) {
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode(a.body));
      }
      await r.response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);

  // ---- Sign-in ----------------------------------------------------------------

  Map<String, String> authorize = {};

  /// What a browser does with the sign-in page when the user agrees.
  Future<bool> browser(Uri page, {String? state, String? error}) async {
    authorize = page.queryParameters;
    final back = Uri.parse(authorize['redirect_uri']!).replace(queryParameters: {
      if (error == null) 'code': 'a-code' else 'error': error,
      'state': state ?? authorize['state']!,
    });
    unawaited(http.get(back).then((_) {}, onError: (_) {}));
    return true;
  }

  Answer _token(Map<String, String> form) {
    tokenForms.add(form);
    if (beforeToken?.call(form) case final a?) return a;
    if (form['client_id'] != clientId) return answer(400, {'error': 'invalid_client'});
    if (form['grant_type'] == 'authorization_code') {
      final right = base64UrlEncode(sha256.convert(ascii.encode(form['code_verifier']!)).bytes).replaceAll('=', '');
      if (form['code'] != 'a-code' || right != authorize['code_challenge'] || form['redirect_uri'] != authorize['redirect_uri']) {
        return answer(400, {'error': 'invalid_grant'});
      }
    } else if (form['refresh_token'] != refresh) {
      return answer(400, {'error': 'invalid_grant'});
    }
    _issued++;
    access = 'access-$_issued';
    refresh = 'refresh-$_issued';
    return answer(200, {'access_token': access, 'refresh_token': refresh, 'token_type': 'Bearer', 'expires_in': 3600});
  }

  // ---- Lists ------------------------------------------------------------------

  Answer _api(HttpRequest r) {
    final path = r.uri.path.replaceFirst('/v1', ''), q = r.uri.queryParameters;
    asked.add('$path${q['offset'] == null ? '' : '@${q['offset']}'}');
    if (before?.call(path, q) case final a?) return a;
    if (r.headers.value('authorization') != 'Bearer $access') {
      return answer(401, {'error': {'status': 401, 'message': 'The access token expired'}});
    }
    final offset = int.parse(q['offset'] ?? '0'), limit = int.parse(q['limit'] ?? '20');
    Answer page(List<Object?> all, int max) => limit > max
        ? answer(400, {'error': {'status': 400, 'message': 'Invalid limit'}})
        : answer(200, {'items': all.skip(offset).take(limit).toList(), 'total': all.length, 'offset': offset});
    if (path == '/me') return answer(200, {'id': user, 'display_name': 'Sam Example'});
    if (path == '/me/tracks') return page([for (final s in liked) {'track': s}], 50);
    if (path == '/me/player/recently-played') return page([for (final s in recent) {'track': s}], 50);
    if (path == '/me/playlists') {
      return page([
        for (final l in lists)
          {
            'id': l.id,
            'name': 'List ${l.id}',
            'owner': {'id': l.owner, 'display_name': l.owner == 'me' ? 'Sam Example' : 'Someone else'},
            'collaborative': l.collaborative,
            'snapshot_id': l.snapshot,
            if (l.owner == 'me') oldNames ? 'tracks' : 'items': {'total': l.songs.length},
          },
      ], 50);
    }
    final list = RegExp(r'^/playlists/(\w+)/items$').firstMatch(path);
    if (list != null) {
      final l = lists.firstWhere((l) => l.id == list[1]);
      if (l.closed || (l.owner != 'me' && !l.collaborative)) {
        return answer(403, {'error': {'status': 403, 'message': 'Forbidden'}});
      }
      return page([for (final s in l.songs) {oldNames ? 'track' : 'item': s, 'is_local': s?['is_local'] ?? false}], 100);
    }
    if (path == '/search') {
      return limit > 10
          ? answer(400, {'error': {'status': 400, 'message': 'Invalid limit'}})
          : answer(200, {
              'tracks': {
                'items': [for (var i = offset; i < offset + limit && i < 14; i++) songJson('found$i')],
              },
            });
    }
    return answer(404, {'error': {'status': 404, 'message': 'Not found'}});
  }
}
