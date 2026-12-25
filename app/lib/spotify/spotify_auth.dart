/// Signing in with PKCE, which needs no client secret, and keeping the sign-in fresh.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../source/source_http.dart';
import 'doorway.dart';
import 'secrets.dart';

/// Spotify wants to be left alone for [wait]. Found in [AppFailure.cause].
class RetryAfter {
  const RetryAfter(this.wait);
  final Duration wait;

  static AppFailure failure(Duration wait) => AppFailure(
      FailureKind.rateLimited,
      wait.inSeconds < 90
          ? 'Spotify needs a short break. Try again in a minute.'
          : 'Spotify needs a break. Try again in ${wait.inMinutes < 90 ? '${wait.inMinutes + 1} minutes' : '${wait.inHours + 1} hours'}.',
      RetryAfter(wait));

  /// The header is in seconds. Without one, half a minute is Spotify's own window.
  static Duration of(http.Response r) =>
      Duration(seconds: (int.tryParse(r.headers['retry-after']?.trim() ?? '') ?? 30).clamp(1, 7 * 24 * 3600));
}

class SpotifyAuth {
  SpotifyAuth({
    required Secrets secrets,
    required http.Client client,
    required Doorway Function() doorway,
    required Future<bool> Function(Uri) openBrowser,
    Uri? accounts,
    this.patience = const Duration(minutes: 5),
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? now,
  })  : _secrets = secrets,
        _client = client,
        _doorway = doorway,
        _openBrowser = openBrowser,
        _accounts = accounts ?? Uri.parse('https://accounts.spotify.com'),
        _now = now ?? DateTime.now;

  static const _clientKey = 'spotify.clientId', _tokenKey = 'spotify.tokens';

  /// Only what the app does: read lists, see what is playing, and control it.
  static const scopes = [
    'user-library-read',
    'playlist-read-private',
    'user-read-recently-played',
    'user-read-playback-state',
    'user-modify-playback-state',
  ];
  static const _expired =
      AppFailure(FailureKind.needsVerification, 'Your Spotify sign-in has run out. Sign in again in the Spotify menu.');
  static const _notLinked = AppFailure(FailureKind.needsVerification, 'Sign in to Spotify first, in the Spotify menu.');

  final Secrets _secrets;
  final http.Client _client;
  final Doorway Function() _doorway;
  final Future<bool> Function(Uri) _openBrowser;
  final Uri _accounts;
  final Duration patience, timeout;
  final DateTime Function() _now;

  /// Called when Spotify ends the sign-in by itself.
  VoidCallback? onExpired;

  String? _clientId, _access, _refresh;
  DateTime _until = DateTime.fromMillisecondsSinceEpoch(0);
  String? get clientId => _clientId;
  bool get signedIn => _refresh != null;

  /// Raised by every sign-in and sign-out; answers to older questions are dropped.
  int _era = 0;
  Future<String>? _refreshing;
  Doorway? _open;

  Future<void> restore() async {
    _clientId = await _secrets.read(_clientKey);
    final saved = await _secrets.read(_tokenKey);
    if (saved == null) return;
    try {
      final j = jsonDecode(saved) as Map<String, Object?>;
      _access = j['access'] as String?;
      _refresh = j['refresh'] as String?;
      _until = DateTime.fromMillisecondsSinceEpoch(j['until']! as int);
    } catch (_) {
      _access = _refresh = null; // damaged, so sign in again
    }
  }

  Future<void> setClientId(String id) async {
    id = id.trim();
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(id)) {
      throw const AppFailure(
          FailureKind.unknown, 'A client id has 32 letters and numbers. Copy it from the settings of your app at Spotify.');
    }
    if (id == _clientId) return;
    await forget(); // a sign-in belongs to the app it was made with
    await _secrets.write(_clientKey, id);
    _clientId = id;
  }

  static String _random(int bytes) {
    final r = Random.secure();
    return base64UrlEncode([for (var i = 0; i < bytes; i++) r.nextInt(256)]).replaceAll('=', '');
  }

  /// Returns false when the user cancelled, here or at Spotify.
  Future<bool> signIn() async {
    final id = _clientId;
    if (id == null) throw const AppFailure(FailureKind.unknown, 'Set up Spotify first.');
    cancelSignIn();
    final era = ++_era;
    final door = _open = _doorway();
    try {
      final back = await door.open();
      if (era != _era) return false;
      final verifier = _random(64), state = _random(24);
      final page = _accounts.replace(path: '/authorize', queryParameters: {
        'client_id': id,
        'response_type': 'code',
        'redirect_uri': '$back',
        'state': state,
        'scope': scopes.join(' '),
        'code_challenge_method': 'S256',
        'code_challenge': base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', ''),
      });
      final arrival = door.arrival((u) => u.queryParameters['state'] == state);
      arrival.ignore(); // awaited below, but closing the door may end it sooner
      if (!await _openBrowser(page)) {
        throw const AppFailure(FailureKind.unknown, 'No browser could be opened for the Spotify sign-in.');
      }
      final Uri uri;
      try {
        uri = await arrival.timeout(patience);
      } on StateError {
        return false;
      } on TimeoutException {
        throw const AppFailure(FailureKind.needsVerification, 'The Spotify sign-in was not finished in time. Try again.');
      }
      if (era != _era) return false;
      final q = uri.queryParameters;
      if (q['error'] == 'access_denied') return false;
      final code = q['code'];
      if (code == null) {
        throw AppFailure(FailureKind.blocked, 'Spotify did not allow the sign-in. Check the setup steps.', q['error']);
      }
      final j = await _ask({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': '$back',
        'client_id': id,
        'code_verifier': verifier,
      });
      if (era != _era) return false;
      if (j['refresh_token'] is! String) {
        throw const AppFailure(FailureKind.unknown, 'Spotify did not finish the sign-in. Try again.');
      }
      await _keep(j);
      return true;
    } finally {
      await door.close();
      if (_open == door) _open = null;
    }
  }

  bool get signingIn => _open != null;

  void cancelSignIn() {
    if (_open == null) return;
    _era++;
    unawaited(_open!.close());
    _open = null;
  }

  /// A token that works for at least another minute. [refused] is one that Spotify just turned down.
  Future<String> token({String? refused}) {
    if (_refresh == null) return Future.error(_notLinked);
    final a = _access;
    if (a != null && a != refused && _until.isAfter(_now().add(const Duration(minutes: 1)))) return Future.value(a);
    // One refresh at a time: a second one would spend a refresh token that has just been replaced.
    return _refreshing ??= _renew().whenComplete(() => _refreshing = null);
  }

  Future<String> _renew() async {
    final era = _era;
    final Map<String, Object?> j;
    try {
      j = await _ask({'grant_type': 'refresh_token', 'refresh_token': _refresh!, 'client_id': _clientId!});
    } on AppFailure catch (e) {
      if (e.cause == 'invalid_grant' && era == _era) {
        _access = _refresh = null;
        await _secrets.delete(_tokenKey);
        onExpired?.call();
        throw _expired;
      }
      rethrow;
    }
    if (era != _era) throw _notLinked;
    await _keep(j);
    return _access!;
  }

  Future<void> _keep(Map<String, Object?> j) async {
    _access = j['access_token']! as String;
    if (j['refresh_token'] case final String r) _refresh = r;
    _until = _now().add(Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 3600));
    await _secrets.write(
        _tokenKey, jsonEncode({'access': _access, 'refresh': _refresh, 'until': _until.millisecondsSinceEpoch}));
  }

  Future<Map<String, Object?>> _ask(Map<String, String> form) async {
    final http.Response r;
    try {
      r = await _client.post(_accounts.replace(path: '/api/token'), body: form).timeout(timeout);
    } on Exception catch (e) {
      throw SourceHttp.errorFailure('Spotify', e);
    }
    if (r.statusCode == 429) throw RetryAfter.failure(RetryAfter.of(r));
    Object? j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      j = null;
    }
    if (r.statusCode == 200 && j is Map<String, Object?> && j['access_token'] is String) return j;
    if (r.statusCode >= 500) throw SourceHttp.statusFailure('Spotify', r.statusCode);
    throw switch (j is Map ? j['error'] : null) {
      'invalid_grant' => const AppFailure(FailureKind.needsVerification, 'Spotify did not accept the sign-in. Try again.', 'invalid_grant'),
      'invalid_client' => const AppFailure(FailureKind.blocked, 'Spotify does not know this client id. Check it in the setup steps.'),
      _ => AppFailure(FailureKind.unknown, 'Spotify did not finish the sign-in. Try again.', r.statusCode),
    };
  }

  /// Signs out on this device. The client id stays, so that signing in again is one step.
  Future<void> forget() async {
    cancelSignIn();
    _era++;
    _access = _refresh = null;
    await _secrets.delete(_tokenKey);
  }
}
