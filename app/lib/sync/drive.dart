/// The place at Google where the devices leave their copies: a folder of the app's own in the user's Drive. It holds
/// nothing else, no other app can look into it, and this one cannot see the rest of the Drive.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../bring/google_sign_in.dart';
import '../bring/wanted.dart';
import '../core/models.dart';
import '../source/source_http.dart';

class CloudFile {
  const CloudFile({required this.id, required this.name, required this.md5, required this.changed});
  final String id, name, md5;

  /// By Google's clock.
  final DateTime changed;
}

/// Whose Drive it is. [id] stays the same when the address changes.
typedef CloudOwner = ({String id, String? email});

/// Throws [AppFailure] only. [FailureKind.needsVerification] means that the user has to sign in again.
abstract interface class CloudFolder {
  /// Completes with what gets the user in again later, or null when they refused or [cancel] was called.
  Future<String?> signIn(void Function(SignInTask task) show);
  void cancel();

  /// Goes on with an earlier sign-in, or with none.
  set pass(String? refresh);

  Future<CloudOwner> owner();
  Future<List<CloudFile>> list();
  /// Throws a [FormatException] when it is larger than anything this app writes.
  Future<List<int>> read(CloudFile file);

  /// Replaces [over], or makes a new one.
  Future<CloudFile> write(String name, List<int> bytes, {CloudFile? over});
  Future<void> delete(CloudFile file);
  void close();
}

class GoogleDrive implements CloudFolder {
  GoogleDrive({
    required String clientId,
    required String clientSecret,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
  })  : _client = client ?? http.Client(),
        _owned = client == null,
        _now = now ?? DateTime.now,
        _wait = wait ?? ((d) => Future<void>.delayed(d)) {
    _signIn = GoogleSignIn(
        clientId: clientId, clientSecret: clientSecret, scope: _scope, client: _client, now: _now, wait: _wait);
  }

  /// Only the app's own folder.
  static const _scope = 'https://www.googleapis.com/auth/drive.appdata';
  static const _space = 'appDataFolder';
  static const maxFile = 20 * 1024 * 1024;
  static const _fields = 'id,name,md5Checksum,modifiedTime';
  static const _signInFirst = AppFailure(FailureKind.needsVerification, 'Sign in to Google first.');

  final http.Client _client;
  final bool _owned;
  final Duration timeout;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;
  late final GoogleSignIn _signIn;

  String? _refresh;
  GoogleTokens? _tokens;

  @override
  Future<String?> signIn(void Function(SignInTask task) show) async {
    final tokens = await _signIn.signIn(show);
    if (tokens == null) return null;
    if (tokens.refresh == null) {
      throw const AppFailure(FailureKind.unknown, 'Google did not finish the sign-in, so try again.');
    }
    _tokens = tokens;
    return _refresh = tokens.refresh;
  }

  @override
  void cancel() => _signIn.cancel();

  @override
  set pass(String? refresh) {
    _refresh = refresh;
    _tokens = null;
  }

  /// A minute early, so that it does not run out on the way.
  Future<String> _access() async {
    final now = _tokens;
    if (now != null && _now().isBefore(now.until.subtract(const Duration(minutes: 1)))) return now.access;
    final refresh = _refresh ?? (throw _signInFirst);
    final next = await _signIn.renew(refresh);
    if (_refresh != refresh) throw _signInFirst; // signed out meanwhile
    _tokens = next;
    return next.access;
  }

  @override
  Future<CloudOwner> owner() async {
    final user = objectIn((await _json('GET', _api('about', {'fields': 'user(permissionId,emailAddress)'})))['user']);
    final id = user['permissionId'];
    if (id is! String || id.isEmpty) throw unreadable('Google Drive');
    return (id: id, email: textOf(user['emailAddress']));
  }

  @override
  Future<List<CloudFile>> list() async {
    final found = <CloudFile>[];
    String? next;
    for (var page = 0; page < 10; page++) {
      final j = await _json('GET',
          _api('files', {'spaces': _space, 'pageSize': '100', 'fields': 'nextPageToken,files($_fields)', 'pageToken': ?next}));
      found.addAll(objectsIn(j['files']).map(_file).nonNulls);
      final more = j['nextPageToken'];
      if (more is! String || more.isEmpty || more == next) break;
      next = more;
    }
    return found;
  }

  static CloudFile? _file(Map<String, Object?> j) {
    final changed = j['modifiedTime'];
    return switch ((j['id'], j['name'], j['md5Checksum'], changed is String ? DateTime.tryParse(changed) : null)) {
      (final String id, final String name, final String md5, final DateTime at) =>
        CloudFile(id: id, name: name, md5: md5, changed: at),
      _ => null,
    };
  }

  @override
  Future<List<int>> read(CloudFile file) async {
    try {
      return (await _ask('GET', _api('files/${Uri.encodeComponent(file.id)}', {'alt': 'media'}), most: maxFile)).bodyBytes;
    } on AppFailure catch (e) {
      throw e.cause == tooMuch ? const FormatException('too large') : e;
    }
  }

  @override
  Future<CloudFile> write(String name, List<int> bytes, {CloudFile? over}) async {
    const type = 'application/gzip';
    final Map<String, Object?> j;
    if (over != null) {
      j = await _json('PATCH', _api('files/${Uri.encodeComponent(over.id)}', {'uploadType': 'media', 'fields': _fields}, upload: true),
          body: bytes, type: type);
    } else {
      const edge = 'phonl-edge-7d1f0c6b2a';
      final about = jsonEncode({'name': name, 'parents': [_space]});
      j = await _json(
        'POST',
        _api('files', {'uploadType': 'multipart', 'fields': _fields}, upload: true),
        type: 'multipart/related; boundary=$edge',
        body: [
          ...utf8.encode('--$edge\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$about\r\n'
              '--$edge\r\nContent-Type: $type\r\n\r\n'),
          ...bytes,
          ...utf8.encode('\r\n--$edge--\r\n'),
        ],
      );
    }
    return _file(j) ?? (throw unreadable('Google Drive'));
  }

  @override
  Future<void> delete(CloudFile file) async {
    try {
      await _ask('DELETE', _api('files/${Uri.encodeComponent(file.id)}', const {}));
    } on AppFailure catch (e) {
      if (e.cause != 404) rethrow; // gone is gone
    }
  }

  static Uri _api(String path, Map<String, String> query, {bool upload = false}) =>
      Uri.parse('https://www.googleapis.com${upload ? '/upload' : ''}/drive/v3/$path').replace(queryParameters: query.isEmpty ? null : query);

  Future<Map<String, Object?>> _json(String method, Uri url, {List<int>? body, String? type}) async =>
      answerIn(await _ask(method, url, body: body, type: type)) ?? (throw unreadable('Google Drive'));

  Future<http.Response> _ask(String method, Uri url, {List<int>? body, String? type, int most = maxAnswer}) async {
    for (var attempt = 0;; attempt++) {
      final token = await _access();
      final r = await askAccount('Google Drive', _client, url,
          token: token, method: method, body: body, type: type, most: most, timeout: timeout);
      if (r.statusCode >= 200 && r.statusCode < 300) return r;
      if (attempt == 0 && r.statusCode == 401) {
        // The pass ran out early, or was taken back. Asking for a new one tells which.
        if (_tokens?.access == token) _tokens = null;
        continue;
      }
      if (attempt == 0 && r.statusCode >= 500) {
        await _wait(const Duration(seconds: 1));
        continue;
      }
      throw _failure(r);
    }
  }

  static AppFailure _failure(http.Response r) {
    final error = objectIn(answerIn(r)?['error']);
    final reasons = {
      for (final e in [...objectsIn(error['errors']), ...objectsIn(error['details'])]) e['reason'],
    };
    bool said(Set<String> any) => reasons.any(any.contains);
    if (said(const {'storageQuotaExceeded'})) {
      return AppFailure(FailureKind.storage, 'Your Google storage is full, so nothing can be saved there.', r.statusCode);
    }
    if (said(const {'rateLimitExceeded', 'userRateLimitExceeded', 'dailyLimitExceeded', 'RATE_LIMIT_EXCEEDED'})) {
      return AppFailure(FailureKind.rateLimited, 'Google Drive wants a break. PhonL tries again by itself.', r.statusCode);
    }
    if (said(const {'accessNotConfigured', 'SERVICE_DISABLED'})) {
      return AppFailure(FailureKind.blocked, 'The Google Drive API is not switched on in the Google project.', r.statusCode);
    }
    if (r.statusCode == 401 || said(const {'insufficientPermissions', 'ACCESS_TOKEN_SCOPE_INSUFFICIENT'})) {
      return AppFailure(FailureKind.needsVerification, 'Google does not let PhonL in any more, so sign in again.', r.statusCode);
    }
    return statusFailure('Google Drive', r.statusCode);
  }

  @override
  void close() {
    cancel();
    pass = null;
    if (_owned) _client.close();
  }
}
