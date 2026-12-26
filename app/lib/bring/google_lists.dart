/// Reads the user's own YouTube playlists through Google's official interface.
library;

import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../data/codec.dart';
import '../source/source_http.dart';
import 'google_sign_in.dart';
import 'wanted.dart';

/// A length as YouTube writes it, such as PT1H2M3S or P1DT2H. Null when it is not one.
Duration? isoDuration(Object? text) {
  if (text is! String) return null;
  final m = RegExp(r'^P(?:(\d{1,6})W)?(?:(\d{1,6})D)?(?:T(?:(\d{1,6})H)?(?:(\d{1,6})M)?(?:(\d{1,9})S)?)?$')
      .firstMatch(text);
  if (m == null || [1, 2, 3, 4, 5].every((i) => m[i] == null)) return null;
  int n(int i) => int.parse(m[i] ?? '0');
  return Duration(days: 7 * n(1) + n(2), hours: n(3), minutes: n(4), seconds: n(5));
}

/// The sign-in is only kept in memory. See [GoogleSignIn].
class GoogleLists implements ListAccount, SongLookup {
  GoogleLists({
    required String clientId,
    required String clientSecret,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? now,
    Future<void> Function(Duration)? wait,
  })  : _client = client ?? http.Client(),
        _owned = client == null,
        _now = now ?? DateTime.now,
        _wait = wait ?? ((d) => Future<void>.delayed(d)) {
    _signIn = GoogleSignIn(
        clientId: clientId, clientSecret: clientSecret, scope: _scope, client: _client, timeout: timeout, now: _now, wait: _wait);
  }

  static const _scope = 'https://www.googleapis.com/auth/youtube.readonly';
  static const _liked = 'LL';
  static const _maxListPages = 20, _maxSongs = 5000;

  /// YouTube's number for music among its kinds of video.
  static const _music = '10';

  static const _expired = AppFailure(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.');
  static const _notSignedIn = AppFailure(FailureKind.needsVerification, 'Sign in to YouTube first.');

  final http.Client _client;
  final bool _owned;
  final Duration timeout;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _wait;
  late final GoogleSignIn _signIn;

  String? _access;
  DateTime _until = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  String get service => 'YouTube';

  @override
  bool get signedIn => _access != null && _now().isBefore(_until);

  @override
  Future<bool> signIn(void Function(SignInTask task) show) async {
    final tokens = await _signIn.signIn(show);
    if (tokens == null) return false;
    _access = tokens.access;
    _until = tokens.until;
    return true;
  }

  @override
  void cancel() => _signIn.cancel();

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

  /// What Google gave runs out by itself within the hour.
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
