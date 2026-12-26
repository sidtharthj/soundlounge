/// Reads the user's own Spotify playlists. Only names and lengths come from there; the songs are found on YouTube.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../source/source_http.dart';
import 'doorway.dart';
import 'google_sign_in.dart' show answerIn, askAccount, objectIn, objectsIn, quietFailure, textOf, unreadable;
import 'wanted.dart';

/// Signs in with PKCE, which needs no client secret. The token stays in memory.
class SpotifyLists implements ListAccount {
  SpotifyLists({
    required this.clientId,
    required Doorway Function() doorway,
    required Future<bool> Function(Uri) openBrowser,
    http.Client? client,
    Uri? accounts,
    Uri? api,
    this.patience = const Duration(minutes: 5),
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
  })  : _doorway = doorway,
        _openBrowser = openBrowser,
        _client = client ?? http.Client(),
        _owned = client == null,
        _accounts = accounts ?? Uri.parse('https://accounts.spotify.com'),
        _api = api ?? Uri.parse('https://api.spotify.com/v1'),
        _now = now ?? DateTime.now,
        _wait = wait ?? ((d) => Future<void>.delayed(d));

  /// Reading lists, and nothing else.
  static const scopes = ['playlist-read-private', 'playlist-read-collaborative', 'user-library-read'];
  static const _liked = 'liked';
  static const _page = 50;

  /// 20,000 entries, so that a list without an end does end.
  static const _maxPages = 400;
  static const _longestWait = Duration(seconds: 30);

  static const _expired = AppFailure(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.');
  static const _notSignedIn = AppFailure(FailureKind.needsVerification, 'Sign in to Spotify first.');
  static const _unfinished = AppFailure(FailureKind.unknown, 'Spotify did not finish the sign-in, so try again.');

  final String clientId;
  final Doorway Function() _doorway;
  final Future<bool> Function(Uri) _openBrowser;
  final http.Client _client;
  final bool _owned;
  final Uri _accounts, _api;

  /// How long the user has in the browser.
  final Duration patience;
  final Duration timeout;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;

  String? _access;
  DateTime _until = DateTime.fromMillisecondsSinceEpoch(0);

  /// Completed by [cancel]. There while somebody is signing in.
  Completer<void>? _stop;
  Doorway? _door;

  @override
  String get service => 'Spotify';

  @override
  bool get signedIn => _access != null && _now().isBefore(_until);

  @override
  Future<bool> signIn(void Function(SignInTask task) show) async {
    final before = _door;
    cancel();
    final stop = _stop = Completer<void>();
    try {
      return await Future.any([_signIn(show, stop, before), stop.future.then((_) => false)]);
    } catch (e) {
      throw quietFailure(service, e);
    } finally {
      if (_stop == stop) _stop = null;
    }
  }

  @override
  void cancel() {
    _stop?.complete();
    _stop = null;
    _door?.close().ignore();
    _door = null;
  }

  static String _random(int bytes) {
    final r = Random.secure();
    return base64UrlEncode([for (var i = 0; i < bytes; i++) r.nextInt(256)]).replaceAll('=', '');
  }

  Future<bool> _signIn(void Function(SignInTask task) show, Completer<void> stop, Doorway? before) async {
    try {
      await before?.close(); // it may still hold the usual port
    } catch (_) {
      // Another port will do.
    }
    if (stop.isCompleted) return false;
    final door = _door = _doorway();
    try {
      final Uri back;
      try {
        back = await door.open();
      } catch (e) {
        throw AppFailure(FailureKind.unknown, 'The way back from the browser could not be opened, so try again.',
            '${e.runtimeType}');
      }
      if (stop.isCompleted) return false;
      final verifier = _random(64), state = _random(24);
      final page = _accounts.replace(path: '/authorize', queryParameters: {
        'client_id': clientId,
        'response_type': 'code',
        'redirect_uri': '$back',
        'state': state,
        'scope': scopes.join(' '),
        'code_challenge_method': 'S256',
        'code_challenge': base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', ''),
      });
      final arrival = door.arrival((u) => u.queryParameters['state'] == state);
      arrival.ignore(); // awaited below, but closing the door may end it sooner
      show(SignInTask(page: page));
      if (!await _opened(page)) {
        throw const AppFailure(FailureKind.unknown, 'No browser could be opened for the Spotify sign-in.');
      }
      final Uri uri;
      try {
        uri = await arrival.timeout(patience);
      } on StateError {
        return false; // the door was closed
      } on TimeoutException {
        throw const AppFailure(
            FailureKind.needsVerification, 'The Spotify sign-in was not finished in time, so try again.');
      }
      if (stop.isCompleted) return false;
      final q = uri.queryParameters, code = q['code'];
      if (q['error'] == 'access_denied') return false;
      if (code == null) throw const AppFailure(FailureKind.blocked, 'Spotify did not allow the sign-in.');
      final j = await _exchange({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': '$back',
        'client_id': clientId,
        'code_verifier': verifier,
      });
      if (stop.isCompleted) return false;
      final token = j['access_token'], lasts = j['expires_in'];
      if (token is! String || token.isEmpty) throw _unfinished;
      _access = token;
      _until = _now().add(Duration(seconds: lasts is num ? lasts.toInt() : 3600));
      return true;
    } finally {
      try {
        await door.close();
      } catch (_) {
        // Nobody comes through it any more.
      }
      if (_door == door) _door = null;
    }
  }

  Future<bool> _opened(Uri page) async {
    try {
      return await _openBrowser(page);
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, Object?>> _exchange(Map<String, String> form) async {
    final r = await askAccount(service, _client, _accounts.replace(path: '/api/token'), form: form, timeout: timeout);
    final j = answerIn(r) ?? const {};
    if (r.statusCode == 200) return j;
    if (r.statusCode == 429) throw _rest(_restIn(r));
    if (r.statusCode >= 500) throw statusFailure(service, r.statusCode);
    throw switch (j['error']) {
      'invalid_grant' =>
        const AppFailure(FailureKind.needsVerification, 'Spotify did not accept the sign-in, so try again.'),
      'invalid_client' => const AppFailure(FailureKind.blocked, 'Spotify does not know this app\'s key.'),
      _ => AppFailure(_unfinished.kind, _unfinished.message, r.statusCode),
    };
  }

  @override
  Future<List<AccountList>> lists() async {
    final me = (await _get('/me'))['id'];
    if (me is! String || me.isEmpty) {
      throw const AppFailure(FailureKind.unknown, 'Spotify did not say whose account this is.');
    }
    final found = <String, AccountList>{_liked: const AccountList(id: _liked, title: 'Liked on Spotify')};
    final own = await _all('/me/playlists', (p) => _own(p, me));
    for (final l in own.found) {
      found[l.id] ??= l;
    }
    return found.values.toList();
  }

  /// Null for playlists the user only follows: Spotify gives their songs to nobody but the owner.
  static AccountList? _own(Object? entry, String me) {
    final p = objectIn(entry), id = p['id'], count = objectIn(p['items'] ?? p['tracks'])['total'];
    if (id is! String || !_isId(id)) return null;
    if (objectIn(p['owner'])['id'] != me && p['collaborative'] != true) return null;
    return AccountList(id: id, title: textOf(p['name']) ?? 'Untitled', count: count is num ? count.toInt() : null);
  }

  static bool _isId(String id) => RegExp(r'^[0-9A-Za-z]+$').hasMatch(id);

  @override
  Future<WantedList> songs(AccountList list, {void Function(int done)? progress}) async {
    if (!_isId(list.id)) throw statusFailure(service, 404);
    final all = await _all(list.id == _liked ? '/me/tracks' : '/playlists/${list.id}/items', _song, progress);
    return WantedList(title: list.title, songs: all.found, leftOut: all.leftOut);
  }

  /// Null for podcasts, files of the user and songs that were withdrawn.
  static WantedSong? _song(Object? entry) {
    final e = objectIn(entry), item = objectIn(e['item'] ?? e['track']);
    final title = textOf(item['name']), ms = item['duration_ms'];
    if (textOf(item['id']) == null || title == null) return null;
    if (item['is_local'] == true || (item['type'] ?? 'track') != 'track') return null;
    return WantedSong(
      title: title,
      artist: [for (final a in objectsIn(item['artists'])) ?textOf(a['name'])].take(2).join(', '),
      duration: Duration(milliseconds: ms is num && ms > 0 ? ms.toInt() : 0),
    );
  }

  /// A whole list, page after page, as [read] understands its entries. The places are counted here and the links to further pages are left
  /// alone, so the token can only ever go to the address of the interface itself.
  Future<({List<T> found, int leftOut})> _all<T extends Object>(String path, T? Function(Object? entry) read,
      [void Function(int done)? progress]) async {
    var found = <T>[], offset = 0, restarts = 0;
    num? total;
    for (var page = 0; page < _maxPages; page++) {
      final j = await _get(path, {'limit': '$_page', 'offset': '$offset'});
      final raw = j['items'], now = j['total'];
      if (raw is! List) throw unreadable(service);
      if (offset > 0 && now != total && restarts < 2) {
        // The list changed meanwhile, so the places no longer match.
        restarts++;
        found = [];
        offset = 0;
        continue;
      }
      total = now is num ? now : null;
      offset += raw.length;
      found.addAll([for (final e in raw) ?read(e)]);
      progress?.call(found.length);
      if (raw.isEmpty || (total == null ? raw.length < _page : offset >= total)) break;
    }
    return (found: found, leftOut: offset - found.length);
  }

  Future<Map<String, Object?>> _get(String path, [Map<String, String>? query]) async {
    final url = _api.replace(path: '${_api.path}$path', queryParameters: query);
    for (var rests = 0, stumbled = false;;) {
      final token = _access;
      if (token == null) throw _notSignedIn;
      if (!signedIn) {
        _access = null;
        throw _expired;
      }
      final r = await askAccount(service, _client, url, token: token, timeout: timeout);
      if (r.statusCode == 200) return answerIn(r) ?? (throw unreadable(service));
      if (r.statusCode == 401) {
        if (_access == token) _access = null;
        throw _expired;
      }
      if (r.statusCode == 429) {
        final rest = _restIn(r);
        if (rest > _longestWait || ++rests > 5) throw _rest(rest);
        await _wait(rest);
      } else if (r.statusCode >= 500 && !stumbled) {
        stumbled = true; // one more try when Spotify itself stumbles
        await _wait(const Duration(seconds: 1));
      } else {
        throw _refusal(r);
      }
    }
  }

  /// The header is in seconds. Without one, half a minute is Spotify's own window.
  static Duration _restIn(http.Response r) =>
      Duration(seconds: (int.tryParse(r.headers['retry-after']?.trim() ?? '') ?? 30).clamp(1, 7 * 24 * 3600));

  static AppFailure _rest(Duration d) => AppFailure(
      FailureKind.rateLimited,
      'Spotify needs a break, so try again in '
      '${d.inSeconds < 60 ? 'a minute' : d.inMinutes < 90 ? '${d.inMinutes + 1} minutes' : '${d.inHours + 1} hours'}.',
      429);

  AppFailure _refusal(http.Response r) {
    // Sometimes plain words instead of JSON. Only looked at, never passed on.
    final said = String.fromCharCodes(r.bodyBytes.take(2000)).toLowerCase();
    if (r.statusCode == 403 && said.contains('premium')) {
      return const AppFailure(FailureKind.blocked, 'Spotify needs a Premium account for this.', 403);
    }
    if (r.statusCode == 403 && (said.contains('not registered') || said.contains('developer dashboard'))) {
      return const AppFailure(FailureKind.blocked,
          'The Spotify app does not know this account, so add it under user management there.', 403);
    }
    return statusFailure(service, r.statusCode);
  }

  /// Spotify has no way to end a sign-in from here, but nobody else has the token.
  @override
  Future<void> forget() async {
    cancel();
    _access = null;
  }

  @override
  void close() {
    cancel();
    _access = null;
    if (_owned) _client.close();
  }
}
