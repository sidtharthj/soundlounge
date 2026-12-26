/// Google's sign-in and the app's folder in Drive, as far as the sync uses them. Strict about how it is asked.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class StoredFile {
  StoredFile(this.id, this.name, this.bytes, this.changed);
  final String id, name;
  List<int> bytes;
  DateTime changed;
  Map<String, Object?> get about =>
      {'id': id, 'name': name, 'md5Checksum': '${md5.convert(bytes)}', 'modifiedTime': changed.toUtc().toIso8601String()};
}

class FakeGoogle {
  FakeGoogle() {
    client = MockClient((r) => _answer(r));
  }
  late final http.Client client;

  /// Files by account.
  final Map<String, List<StoredFile>> drives = {};
  List<StoredFile> get files => drives[account] ?? [];

  /// Who is sitting at the browser.
  String account = 'mina';
  bool refuses = false, offline = false;

  /// Answers every question to Drive with this instead.
  http.Response? broken;

  /// Called with each request, before it is answered.
  FutureOr<void> Function(http.Request r)? before;

  /// The answer to the next upload gets lost, though it arrived.
  bool losesAnswer = false;
  DateTime clock = DateTime.utc(2026, 5);
  int pageSize = 100;
  final requests = <http.Request>[];
  final Map<String, String> _access = {}, _refresh = {};
  int _count = 0;

  Iterable<http.Request> asked(String method, String path) => requests.where((r) => r.method == method && r.url.path.contains(path));

  /// Every pass runs out now.
  void expire() => _access.clear();

  /// The user takes the permission back, or Google ends it.
  void revoke() {
    _access.clear();
    _refresh.clear();
  }

  static http.Response _json(Object? body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});
  static http.Response failure(int status, String reason) => _json({
        'error': {
          'code': status,
          'errors': [{'reason': reason}],
        },
      }, status);

  Future<http.Response> _answer(http.Request r) async {
    requests.add(r);
    await before?.call(r);
    if (offline) throw http.ClientException('no route');
    if (r.url.host == 'oauth2.googleapis.com') return _signIn(r);
    if (r.url.host != 'www.googleapis.com' || !r.url.isScheme('https')) throw StateError('asked ${r.url}');
    if (broken case final b?) return b;
    final who = _access[r.headers['Authorization']?.replaceFirst('Bearer ', '')];
    if (who == null) return failure(401, 'authError');
    clock = clock.add(const Duration(seconds: 1));
    final a = _drive(r, drives[who] ??= [], who);
    if (losesAnswer && r.url.path.startsWith('/upload')) {
      losesAnswer = false;
      throw http.ClientException('cut off');
    }
    return a;
  }

  http.Response _signIn(http.Request r) {
    final f = r.bodyFields;
    if (f['client_id'] != 'id') return _json({'error': 'invalid_client'}, 401);
    switch (r.url.path) {
      case '/device/code':
        if (f['scope'] != 'https://www.googleapis.com/auth/drive.appdata') return _json({'error': 'invalid_scope'}, 400);
        return _json({'device_code': 'device', 'user_code': 'ABCD-EFGH', 'verification_url': 'https://www.google.com/device', 'expires_in': 1800, 'interval': 5});
      case '/token' when f['client_secret'] == 'secret':
        if (f['grant_type'] == 'refresh_token') {
          final who = _refresh[f['refresh_token']];
          return who == null ? _json({'error': 'invalid_grant'}, 400) : _json({'access_token': _pass(_access, who), 'expires_in': 3599});
        }
        if (refuses) return _json({'error': 'access_denied'}, 403);
        return _json({'access_token': _pass(_access, account), 'refresh_token': _pass(_refresh, account), 'expires_in': 3599});
    }
    return _json({'error': 'invalid_request'}, 400);
  }

  String _pass(Map<String, String> of, String who) {
    final p = 'pass-${_count++}';
    of[p] = who;
    return p;
  }

  http.Response _drive(http.Request r, List<StoredFile> files, String who) {
    final q = r.url.queryParameters, path = r.url.path;
    if (path == '/drive/v3/about') {
      return _json({'user': {'permissionId': 'number-of-$who', 'emailAddress': '$who@example.org'}});
    }
    if (path == '/drive/v3/files' && r.method == 'GET') {
      if (q['spaces'] != 'appDataFolder') return failure(403, 'insufficientPermissions');
      final at = int.parse(q['pageToken'] ?? '0'), end = at + pageSize;
      return _json({'files': [for (final f in files.skip(at).take(pageSize)) f.about], 'nextPageToken': ?(end < files.length ? '$end' : null)});
    }
    if (path == '/upload/drive/v3/files' && r.method == 'POST' && q['uploadType'] == 'multipart') {
      final type = r.headers['Content-Type']!, edge = '--${type.split('boundary=').last}';
      final all = latin1.decode(r.bodyBytes), parts = all.split(edge);
      if (!type.startsWith('multipart/related') || parts.length != 4 || !parts.last.startsWith('--')) return failure(400, 'badRequest');
      String inner(String p) => p.substring(p.indexOf('\r\n\r\n') + 4, p.length - 2);
      final about = jsonDecode(utf8.decode(latin1.encode(inner(parts[1])))) as Map;
      if ('${about['parents']}' != '[appDataFolder]') return failure(403, 'insufficientParentPermissions');
      final f = StoredFile('file-${_count++}', about['name'] as String, latin1.encode(inner(parts[2])), clock);
      files.add(f);
      return _json(f.about);
    }
    final id = path.split('/').last, f = files.where((f) => f.id == id).firstOrNull;
    if (f == null) return failure(404, 'notFound');
    switch (r.method) {
      case 'GET' when q['alt'] == 'media':
        return http.Response.bytes(f.bytes, 200);
      case 'PATCH' when path.startsWith('/upload/') && q['uploadType'] == 'media':
        f
          ..bytes = r.bodyBytes
          ..changed = clock;
        return _json(f.about);
      case 'DELETE':
        files.remove(f);
        return http.Response('', 204);
    }
    return failure(400, 'badRequest');
  }
}
