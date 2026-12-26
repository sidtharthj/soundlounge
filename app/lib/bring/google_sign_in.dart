/// Signing in at Google, and what every question to an account goes through.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../data/codec.dart';
import '../source/source_http.dart';
import 'wanted.dart';

/// Far more than any page of a playlist takes.
const maxAnswer = 8 * 1024 * 1024;

/// The cause of a failure when the answer was longer than allowed.
const tooMuch = 'too much';

/// One request to an account: a POST when there is a [form], otherwise a GET, unless [method] says something else. A
/// redirect is handed back as it is, so that [token] goes nowhere else. Every error leaves as an [AppFailure] whose cause is only the kind of
/// error: its text could quote the request, and with it the sign-in.
Future<http.Response> askAccount(
  String service,
  http.Client client,
  Uri url, {
  String? token,
  Map<String, String>? form,
  String? method,
  List<int>? body,
  String? type,
  int most = maxAnswer,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final giveUp = Completer<void>();
  Future<http.Response> ask() async {
    final request = http.AbortableRequest(method ?? (form == null ? 'GET' : 'POST'), url, abortTrigger: giveUp.future)
      ..followRedirects = false;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (form != null) request.bodyFields = form;
    if (body != null) request.bodyBytes = body;
    if (type != null) request.headers['Content-Type'] = type;
    final r = await client.send(request);
    final bytes = <int>[];
    await for (final part in r.stream) {
      if (bytes.length + part.length > most) {
        throw AppFailure(FailureKind.unknown, '$service sent far too much, so the answer was not used.', tooMuch);
      }
      bytes.addAll(part);
    }
    return http.Response.bytes(bytes, r.statusCode, headers: r.headers);
  }

  try {
    return await ask().timeout(timeout);
  } catch (e) {
    giveUp.complete();
    throw quietFailure(service, e);
  }
}

/// [errorFailure] without the error itself.
AppFailure quietFailure(String service, Object e) {
  if (e is AppFailure) return e;
  final f = errorFailure(service, e);
  return AppFailure(f.kind, f.message, '${e.runtimeType}');
}

/// Null when the answer is not what it should be. The answer may hold a token, so it is not quoted anywhere.
Map<String, Object?>? answerIn(http.Response r) {
  try {
    final j = jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true));
    return j is Map<String, Object?> ? j : null;
  } on FormatException {
    return null;
  }
}

AppFailure unreadable(String service) =>
    AppFailure(FailureKind.unknown, '$service sent an answer this app could not read.');

/// Fit to be shown; null when nothing is left.
String? textOf(Object? value) {
  final text = value is String ? cleanText(value).trim() : '';
  return text.isEmpty ? null : text;
}

Iterable<Map<String, Object?>> objectsIn(Object? list) =>
    list is List ? list.whereType<Map<String, Object?>>() : const [];

Map<String, Object?> objectIn(Object? value) => value is Map<String, Object?> ? value : const {};

/// [refresh] gets another [access] once that has run out.
typedef GoogleTokens = ({String access, String? refresh, DateTime until});

/// Asks Google for one permission, with a short code that is typed on Google's own page, so the password never comes
/// near this app.
///
/// Nothing here ends a sign-in at Google: that would end every one this app has there, on all of the user's devices.
class GoogleSignIn {
  GoogleSignIn({
    required this.clientId,
    required String clientSecret,
    required this.scope,
    required http.Client client,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
  })  : _clientSecret = clientSecret,
        _client = client,
        _now = now ?? DateTime.now,
        _wait = wait ?? ((d) => Future<void>.delayed(d));

  static final _usualPage = Uri.parse('https://www.google.com/device');
  static const _ranOut = AppFailure(FailureKind.needsVerification, 'The code has run out, so start again.');
  static const _ended = AppFailure(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.');
  static const _unknownKey = AppFailure(FailureKind.blocked, 'Google does not know this app\'s key.');
  static const _unfinished = AppFailure(FailureKind.unknown, 'Google did not finish the sign-in, so try again.');

  final String clientId, scope;
  final String _clientSecret;
  final http.Client _client;
  final Duration timeout;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;

  /// Completed by [cancel]. There while somebody is signing in.
  Completer<void>? _stop;

  /// Null when the user refused or [cancel] was called.
  Future<GoogleTokens?> signIn(void Function(SignInTask task) show) async {
    cancel();
    final stop = _stop = Completer<void>();
    try {
      // Whatever is under way when the user cancels ends by itself, unheard.
      return await Future.any([_signIn(show, stop), stop.future.then((_) => null)]);
    } catch (e) {
      throw quietFailure('Google', e);
    } finally {
      if (_stop == stop) _stop = null;
    }
  }

  void cancel() {
    _stop?.complete();
    _stop = null;
  }

  Future<GoogleTokens?> _signIn(void Function(SignInTask task) show, Completer<void> stop) async {
    final r = await _askGoogle('/device/code', {'client_id': clientId, 'scope': scope});
    if (stop.isCompleted) return null;
    final j = answerIn(r) ?? const {};
    final device = j['device_code'], code = textOf(j['user_code']);
    if (r.statusCode != 200) {
      if (j['error_code'] == 'rate_limit_exceeded') throw statusFailure('Google', 429);
      throw _refusal(r.statusCode, j['error']);
    }
    if (device is! String || code == null) throw _unfinished;
    final until = _now().add(_seconds(j['expires_in'], 1800));
    var pace = _seconds(j['interval'], 5);
    show(SignInTask(page: _googlePage(j['verification_url'] ?? j['verification_uri']), code: code));

    while (true) {
      await _wait(pace);
      if (stop.isCompleted) return null;
      http.Response? r;
      try {
        r = await _askGoogle('/token', {
          'client_id': clientId,
          'client_secret': _clientSecret,
          'device_code': device,
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        });
      } on AppFailure {
        // A phone often loses the network for a moment while it switches to the browser. The code still holds.
      }
      final j = r == null ? const <String, Object?>{} : answerIn(r) ?? const <String, Object?>{};
      if (r?.statusCode == 200) {
        final tokens = _tokens(j);
        if (tokens == null) throw _unfinished;
        return stop.isCompleted ? null : tokens;
      }
      if (stop.isCompleted) return null;
      final error = j['error'];
      if (error == 'access_denied') return null;
      if (error == 'slow_down' || r?.statusCode == 429) {
        pace += const Duration(seconds: 5);
      } else if (r != null && r.statusCode < 500 && error != 'authorization_pending') {
        throw _refusal(r.statusCode, error);
      }
      // Asked after the answer, so that an agreement in the last moment still counts.
      if (!_now().isBefore(until)) throw _ranOut;
    }
  }

  GoogleTokens? _tokens(Map<String, Object?> j) {
    final access = j['access_token'], refresh = j['refresh_token'];
    if (access is! String || access.isEmpty) return null;
    return (access: access, refresh: refresh is String && refresh.isNotEmpty ? refresh : null, until: _now().add(_seconds(j['expires_in'], 3600)));
  }

  /// A new pass for an earlier sign-in. [FailureKind.needsVerification] when that has ended: Google ends it when the
  /// user takes the permission back, and after a week while the project is in testing.
  Future<GoogleTokens> renew(String refresh) async {
    final r = await _askGoogle('/token', {
      'client_id': clientId,
      'client_secret': _clientSecret,
      'refresh_token': refresh,
      'grant_type': 'refresh_token',
    });
    final j = answerIn(r) ?? const <String, Object?>{};
    if (r.statusCode == 200) return _tokens(j) ?? (throw _unfinished);
    throw j['error'] == 'invalid_grant' ? _ended : _refusal(r.statusCode, j['error']);
  }

  Future<http.Response> _askGoogle(String path, Map<String, String> form) =>
      askAccount('Google', _client, Uri.https('oauth2.googleapis.com', path), form: form, timeout: timeout);

  static AppFailure _refusal(int status, Object? error) => switch (error) {
        'expired_token' || 'invalid_grant' => _ranOut,
        'invalid_client' || 'unauthorized_client' => _unknownKey,
        _ when status == 429 || status >= 500 => statusFailure('Google', status),
        _ => AppFailure(FailureKind.blocked, 'Google did not allow the sign-in.', status),
      };

  static Duration _seconds(Object? value, int otherwise) =>
      Duration(seconds: value is num && value > 0 ? value.toInt().clamp(1, 24 * 3600) : otherwise);

  /// The user types a code there, so it has to be a page of Google.
  static Uri _googlePage(Object? address) {
    final uri = address is String ? Uri.tryParse(address) : null;
    return uri != null &&
            uri.isScheme('https') &&
            uri.userInfo.isEmpty &&
            uri.port == 443 &&
            (uri.host == 'google.com' || uri.host.endsWith('.google.com'))
        ? uri
        : _usualPage;
  }
}
