/// Reads the user's own YouTube playlists through Google's official interface, and holds what both accounts
/// need to ask questions without giving the sign-in away.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../data/codec.dart';
import '../source/source_http.dart';
import 'wanted.dart';

/// Far more than any page of a playlist takes.
const _maxAnswer = 8 * 1024 * 1024;

/// One request to an account: a POST when there is a [form], otherwise a GET. A redirect is handed back as it
/// is, so that [token] goes nowhere else. Every error leaves as an [AppFailure] whose cause is only the kind of
/// error: its text could quote the request, and with it the sign-in.
Future<http.Response> askAccount(
  String service,
  http.Client client,
  Uri url, {
  String? token,
  Map<String, String>? form,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final giveUp = Completer<void>();
  Future<http.Response> ask() async {
    final request = http.AbortableRequest(form == null ? 'GET' : 'POST', url, abortTrigger: giveUp.future)
      ..followRedirects = false;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (form != null) request.bodyFields = form;
    final r = await client.send(request);
    final bytes = <int>[];
    await for (final part in r.stream) {
      if (bytes.length + part.length > _maxAnswer) {
        throw AppFailure(FailureKind.unknown, '$service sent far too much, so the answer was not used.');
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

/// A length as YouTube writes it, such as PT1H2M3S or P1DT2H. Null when it is not one.
Duration? isoDuration(Object? text) {
  if (text is! String) return null;
  final m = RegExp(r'^P(?:(\d{1,6})W)?(?:(\d{1,6})D)?(?:T(?:(\d{1,6})H)?(?:(\d{1,6})M)?(?:(\d{1,9})S)?)?$')
      .firstMatch(text);
  if (m == null || [1, 2, 3, 4, 5].every((i) => m[i] == null)) return null;
  int n(int i) => int.parse(m[i] ?? '0');
  return Duration(days: 7 * n(1) + n(2), hours: n(3), minutes: n(4), seconds: n(5));
}

/// Signs in with a short code that is typed on Google's own page, so the password never comes near this app.
class GoogleLists implements ListAccount, SongLookup {
  GoogleLists({
    required this.clientId,
    required String clientSecret,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
  })  : _clientSecret = clientSecret,
        _client = client ?? http.Client(),
        _owned = client == null,
        _now = now ?? DateTime.now,
        _wait = wait ?? ((d) => Future<void>.delayed(d));

  static const _scope = 'https://www.googleapis.com/auth/youtube.readonly';
  static const _liked = 'LL';
  static const _maxListPages = 20, _maxSongs = 5000;

  /// YouTube's number for music among its kinds of video.
  static const _music = '10';

  static final _usualPage = Uri.parse('https://www.google.com/device');
  static const _ranOut = AppFailure(FailureKind.needsVerification, 'The code has run out, so start again.');
  static const _expired = AppFailure(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.');
  static const _notSignedIn = AppFailure(FailureKind.needsVerification, 'Sign in to YouTube first.');
  static const _unknownKey = AppFailure(FailureKind.blocked, 'Google does not know this app\'s key.');
  static const _unfinished = AppFailure(FailureKind.unknown, 'Google did not finish the sign-in, so try again.');

  final String clientId;
  final String _clientSecret;
  final http.Client _client;
  final bool _owned;
  final Duration timeout;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;

  String? _access;
  DateTime _until = DateTime.fromMillisecondsSinceEpoch(0);

  /// Completed by [cancel]. There while somebody is signing in.
  Completer<void>? _stop;

  @override
  String get service => 'YouTube';

  @override
  bool get signedIn => _access != null && _now().isBefore(_until);

  @override
  Future<bool> signIn(void Function(SignInTask task) show) async {
    cancel();
    final stop = _stop = Completer<void>();
    try {
      // Whatever is under way when the user cancels ends by itself, unheard.
      return await Future.any([_signIn(show, stop), stop.future.then((_) => false)]);
    } catch (e) {
      throw quietFailure('Google', e);
    } finally {
      if (_stop == stop) _stop = null;
    }
  }

  @override
  void cancel() {
    _stop?.complete();
    _stop = null;
  }

  Future<bool> _signIn(void Function(SignInTask task) show, Completer<void> stop) async {
    final r = await _askGoogle('/device/code', {'client_id': clientId, 'scope': _scope});
    if (stop.isCompleted) return false;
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
      if (stop.isCompleted) return false;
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
        final token = j['access_token'];
        if (token is! String || token.isEmpty) throw _unfinished;
        if (stop.isCompleted) {
          // The user agreed and cancelled at the same moment.
          unawaited(_revoke(token));
          return false;
        }
        _access = token;
        _until = _now().add(_seconds(j['expires_in'], 3600));
        return true;
      }
      if (stop.isCompleted) return false;
      final error = j['error'];
      if (error == 'access_denied') return false;
      if (error == 'slow_down' || r?.statusCode == 429) {
        pace += const Duration(seconds: 5);
      } else if (r != null && r.statusCode < 500 && error != 'authorization_pending') {
        throw _refusal(r.statusCode, error);
      }
      // Asked after the answer, so that an agreement in the last moment still counts.
      if (!_now().isBefore(until)) throw _ranOut;
    }
  }

  Future<http.Response> _askGoogle(String path, Map<String, String> form, [Duration? limit]) =>
      askAccount('Google', _client, Uri.https('oauth2.googleapis.com', path), form: form, timeout: limit ?? timeout);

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

  /// When the searches of the day ran out.
  DateTime? _spent;

  @override
  bool get canLook => signedIn && (_spent == null || _now().difference(_spent!) > const Duration(hours: 1));

  @override
  Future<List<Track>> look(String words) async {
    final Map<String, Object?> j;
    try {
      j = await _get('search', {
        'part': 'id',
        'type': 'video',
        'videoEmbeddable': 'true', // others could not be played here
        'maxResults': '10',
        'q': words,
      });
    } on AppFailure catch (e) {
      if (e.kind != FailureKind.rateLimited) rethrow;
      throw AppFailure(FailureKind.rateLimited,
          'Google allows 100 searches a day, and they are used up. Go on tomorrow, or go on now more slowly.', e.cause);
    }
    final ids = [for (final i in objectsIn(j['items'])) ?_id(objectIn(i['id'])['videoId'])];
    final known = await videos(ids.toSet());
    return [for (final id in ids) ?known[id]];
  }

  static String? _id(Object? id) => id is String && isYouTubeId(id) ? id : null;

  @override
  Future<Map<String, Track>> videos(Set<String> ids) async => {
        for (final v in (await _videos(ids)).values)
          v['id']! as String: ?_song(v, onlyMusic: false)?.track,
      };

  @override
  Future<List<AccountList>> lists() async {
    final found = <String, AccountList>{_liked: const AccountList(id: _liked, title: 'Liked on YouTube')};
    String? next;
    for (var page = 0; page < _maxListPages; page++) {
      final Map<String, Object?> j;
      try {
        j = await _get('playlists', {'part': 'snippet,contentDetails', 'mine': 'true', 'maxResults': '50', 'pageToken': ?next});
      } on AppFailure catch (e) {
        // Somebody who never made a channel has no playlists, but may well have liked songs.
        if (page == 0 && e.cause == 404) break;
        rethrow;
      }
      for (final p in objectsIn(j['items'])) {
        final id = p['id'], count = objectIn(p['contentDetails'])['itemCount'];
        if (id is! String || id.isEmpty) continue;
        found[id] ??= AccountList(
          id: id,
          title: textOf(objectIn(p['snippet'])['title']) ?? 'Untitled',
          count: count is num ? count.toInt() : null,
        );
      }
      if (_following(j, next) case final String n) {
        next = n;
      } else {
        break;
      }
    }
    return found.values.toList();
  }

  @override
  Future<WantedList> songs(AccountList list, {void Function(int done)? progress}) async {
    final songs = <WantedSong>[];
    var leftOut = 0, seen = 0;
    String? next;
    while (seen < _maxSongs) {
      final j = await _get('playlistItems', {
        'part': 'snippet,contentDetails,status',
        'playlistId': list.id,
        'maxResults': '50',
        'pageToken': ?next,
      });
      final ids = [
        for (final i in objectsIn(j['items']).take(_maxSongs - seen)) objectIn(i['contentDetails'])['videoId'],
      ];
      seen += ids.length;
      final known = await _videos({for (final id in ids) if (id is String && isYouTubeId(id)) id});
      for (final id in ids) {
        final song = _song(known[id], onlyMusic: list.id == _liked);
        song == null ? leftOut++ : songs.add(song);
      }
      progress?.call(songs.length);
      next = _following(j, next);
      if (next == null) break;
    }
    // More than fits.
    if (next != null && list.count != null && list.count! > seen) leftOut += list.count! - seen;
    return WantedList(title: list.title, songs: songs, leftOut: leftOut);
  }

  /// Private and deleted videos are missing from the answer.
  Future<Map<Object?, Map<String, Object?>>> _videos(Set<String> ids) async {
    if (ids.isEmpty) return const {};
    final j = await _get('videos', {'part': 'snippet,contentDetails', 'id': ids.join(','), 'maxResults': '50'});
    return {for (final v in objectsIn(j['items'])) v['id']: v};
  }

  static WantedSong? _song(Map<String, Object?>? video, {required bool onlyMusic}) {
    if (video == null) return null;
    final id = video['id']! as String, about = objectIn(video['snippet']);
    final duration = isoDuration(objectIn(video['contentDetails'])['duration']) ?? Duration.zero;
    if (duration == Duration.zero || (about['liveBroadcastContent'] ?? 'none') != 'none') return null;
    // Liked videos hold everything a person liked, not only songs.
    if (onlyMusic && (about['categoryId'] ?? _music) != _music) return null;
    final title = textOf(about['title']) ?? 'Untitled';
    final artist = textOf(textOf(about['channelTitle'])?.replaceFirst(RegExp(r' - Topic$'), '')) ?? 'Unknown artist';
    return WantedSong(
      title: title,
      artist: artist,
      duration: duration,
      videoId: id,
      track: Track(
        id: 'youtube:$id',
        title: title,
        artist: artist,
        duration: duration,
        artUrl: youTubeCover(id),
        link: youTubePage(id),
      ),
    );
  }

  /// The mark of the page after this one. The same mark again would go round in circles.
  static String? _following(Map<String, Object?> page, String? current) {
    final next = page['nextPageToken'];
    return next is String && next.isNotEmpty && next != current ? next : null;
  }

  Future<Map<String, Object?>> _get(String path, Map<String, String> query) async {
    for (var again = false;; again = true) {
      final token = _access;
      if (token == null) throw _notSignedIn;
      if (!signedIn) {
        _access = null;
        throw _expired;
      }
      final r = await askAccount(service, _client, Uri.https('www.googleapis.com', '/youtube/v3/$path', query),
          token: token, timeout: timeout);
      if (r.statusCode == 200) return answerIn(r) ?? (throw unreadable(service));
      if (r.statusCode == 401) {
        if (_access == token) _access = null;
        throw _expired;
      }
      if (r.statusCode < 500 || again) {
        final why = _apiFailure(r);
        if (why.kind == FailureKind.rateLimited) _spent = _now();
        throw why;
      }
      await _wait(const Duration(seconds: 1)); // one more try when YouTube itself stumbles
    }
  }

  AppFailure _apiFailure(http.Response r) {
    final error = objectIn(answerIn(r)?['error']);
    final reasons = {
      for (final e in [...objectsIn(error['errors']), ...objectsIn(error['details'])]) e['reason'],
    };
    bool said(Set<String> any) => reasons.any(any.contains);
    if (said(const {'quotaExceeded', 'dailyLimitExceeded', 'rateLimitExceeded', 'userRateLimitExceeded', 'RATE_LIMIT_EXCEEDED'})) {
      return AppFailure(FailureKind.rateLimited,
          'YouTube has had enough requests from this app for today, so try again tomorrow.', r.statusCode);
    }
    if (said(const {'accessNotConfigured', 'SERVICE_DISABLED'})) {
      return AppFailure(
          FailureKind.blocked, 'The YouTube Data API is not switched on in the Google project.', r.statusCode);
    }
    return statusFailure(service, r.statusCode);
  }

  @override
  Future<void> forget() async {
    cancel();
    final token = _access;
    _access = null;
    if (token != null) await _revoke(token);
  }

  /// Best effort: without it, the token runs out within the hour.
  Future<void> _revoke(String token) async {
    try {
      await _askGoogle('/revoke', {'token': token}, const Duration(seconds: 5));
    } on AppFailure {
      // It is gone from here in any case.
    }
  }

  @override
  void close() {
    cancel();
    _access = null;
    if (_owned) _client.close();
  }
}
