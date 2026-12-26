library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../data/codec.dart';
import 'source_http.dart';

/// YouTube's own pages, over a safe connection.
bool isYouTubePage(Uri uri) =>
    uri.isScheme('https') &&
    uri.userInfo.isEmpty &&
    (uri.host == 'youtu.be' || uri.host == 'youtube.com' || uri.host.endsWith('.youtube.com'));

/// Finds YouTube songs, through youtube_explode_dart as published. They play in YouTube's own player,
/// never here. When YouTube refuses to search, that is the answer: see [YouTubeGuard], which can only
/// stop requests and never changes how one is made.
class YouTubeSource implements MusicSource {
  YouTubeSource({http.Client? client})
      : _client = client ?? http.Client(),
        _owned = client == null;

  static const _timeout = Duration(seconds: 45);
  static const _maxPlaylist = 1000;
  static const _name = 'YouTube';

  final http.Client _client;
  final bool _owned;

  @override
  Future<List<Track>> search(String query, {int limit = 25}) async {
    if (query.trim().isEmpty || limit <= 0) return const [];
    return _run((yt) async => _tracks(await yt.search.search(query.trim())).take(limit).toList());
  }

  @override
  bool ownsLink(Uri uri) => isYouTubePage(uri.replace(scheme: 'https'));

  @override
  Future<({String title, List<Track> tracks})> openLink(String link) async {
    final uri = parseLink(link);
    final path = uri == null || !ownsLink(uri) ? null : linkPath(uri);
    String? list, video;
    if (uri != null && path != null) {
      final query = uri.queryParameters;
      if (path.firstOrNull == 'playlist') {
        list = query['list'];
      } else if (uri.host == 'youtu.be') {
        video = path.firstOrNull;
      } else {
        video = path.firstOrNull == 'watch' ? query['v'] : (path.length == 2 ? path[1] : null);
      }
    }
    if (list != null && PlaylistId.validatePlaylistId(list)) {
      return _run((yt) async {
        final page = await yt.playlists.get(list);
        final tracks = _tracks(await yt.playlists.getVideos(list).take(_maxPlaylist).toList()).toList();
        if (tracks.isEmpty) {
          throw const AppFailure(FailureKind.unavailable, 'Nothing on that YouTube playlist can be played.');
        }
        final title = page.title.isEmpty ? 'YouTube playlist' : page.title, more = (page.videoCount ?? 0) > _maxPlaylist;
        return (title: more ? '$title, the first $_maxPlaylist' : title, tracks: tracks);
      });
    }
    if (video == null || !VideoId.validateVideoId(video)) {
      throw const AppFailure(FailureKind.badLink, 'That is not a link to a YouTube song or playlist.');
    }
    return _run((yt) async {
      final tracks = _tracks([await yt.videos.get(video)]).toList();
      if (tracks.isEmpty) {
        throw const AppFailure(FailureKind.unavailable, 'Live streams cannot be played here.');
      }
      return (title: tracks.first.title, tracks: tracks);
    });
  }

  /// YouTube describes a video to any page that wants to embed it, which is all this asks for. The answer has no length.
  @override
  Future<Track> video(String id) async {
    if (!isYouTubeId(id)) throw const AppFailure(FailureKind.unavailable, 'This song could not be found.');
    final guard = YouTubeGuard(_client);
    try {
      final r = await guard
          .get(Uri.https('www.youtube.com', '/oembed', {'format': 'json', 'url': youTubePage(id)}))
          .timeout(const Duration(seconds: 20));
      // Here a refusal is about the one video: private, gone, or not to be played outside YouTube.
      if (const {400, 401, 403, 404}.contains(r.statusCode)) {
        throw const AppFailure(FailureKind.unavailable, 'This song is private, or no longer there.');
      }
      if (r.statusCode != 200) throw statusFailure(_name, r.statusCode);
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, Object?>;
      return Track(
        id: 'youtube:$id',
        title: _text(j['title'] as String? ?? '', 'Untitled'),
        artist: _artist(j['author_name'] as String? ?? ''),
        duration: Duration.zero,
        artUrl: youTubeCover(id),
        link: youTubePage(id),
      );
    } catch (e) {
      throw guard.refusal ?? _failureFor(e);
    }
  }

  @override
  Future<List<Track>> related(Track seed) => _run((yt) async {
        final video = await yt.videos.get(_videoId(seed.id));
        final found = await yt.videos.getRelatedVideos(video);
        return _tracks(found ?? const <Video>[]).where((t) => t.id != seed.id).toList();
      });

  @override
  void close() {
    if (_owned) _client.close();
  }

  String _videoId(String trackId) {
    final id = trackId.replaceFirst('youtube:', '');
    if (VideoId.validateVideoId(id)) return id;
    throw const AppFailure(FailureKind.unavailable, 'This song could not be found.');
  }

  /// Each call gets a fresh guard, so one refusal does not outlive the call it answered.
  Future<T> _run<T>(Future<T> Function(YoutubeExplode yt) work) async {
    final guard = YouTubeGuard(_client);
    final yt = YoutubeExplode(httpClient: YoutubeHttpClient(guard));
    try {
      return await work(yt).timeout(_timeout);
    } catch (e) {
      throw guard.refusal ?? _failureFor(e);
    } finally {
      yt.close();
    }
  }

  AppFailure _failureFor(Object e) => switch (e) {
        AppFailure() => e,
        RequestLimitExceededException() => statusFailure(_name, 429, e),
        FatalFailureException(:final statusCode) => statusFailure(_name, statusCode, e),
        VideoUnplayableException() =>
          AppFailure(FailureKind.unavailable, 'YouTube does not offer this song.', e),
        TransientFailureException() =>
          AppFailure(FailureKind.unavailable, 'YouTube is not answering properly, so try again later.', e),
        // The package throws many kinds of errors when a page is not what it expects.
        FormatException() || Error() || YoutubeExplodeException() =>
          AppFailure(FailureKind.unknown, 'YouTube sent an answer this app could not read.', e),
        _ => errorFailure(_name, e),
      };

  Iterable<Track> _tracks(Iterable<Video> videos) => videos
      .where((v) => !v.isLive && v.duration != null)
      .map((v) => Track(
            id: 'youtube:${v.id.value}',
            title: _text(v.title, 'Untitled'),
            artist: _artist(v.author),
            duration: v.duration!,
            artUrl: youTubeCover(v.id.value),
            link: youTubePage(v.id.value),
          ))
      .toSet();

  static String _artist(String author) => _text(author.replaceFirst(RegExp(r' - Topic$'), ''), 'Unknown artist');

  static String _text(String s, String otherwise) {
    final clean = cleanText(s).trim();
    return clean.isEmpty ? otherwise : clean;
  }
}

/// Sits under the YouTube package and makes a refusal final.
///
/// Left alone, the package answers a 403 or 429 reply by trying again up to five times. This app must
/// not do that, so the first refusal is remembered and every later request of the same call is stopped
/// before it leaves the device. It also asks nobody but YouTube, and stops reading an endless answer.
class YouTubeGuard extends http.BaseClient {
  YouTubeGuard(this._inner);

  final http.Client _inner;

  /// The largest pages are about 2 MB.
  static const _maxAnswer = 24 * 1024 * 1024;

  AppFailure? get refusal => _refusal;
  AppFailure? _refusal;

  static const _check =
      AppFailure(FailureKind.needsVerification, 'YouTube wants a sign-in or robot check first, so it did not answer.');

  static const _elsewhere =
      AppFailure(FailureKind.blocked, 'The answer did not come from YouTube itself, so it was not used.');
  static const _tooLong = AppFailure(FailureKind.unknown, 'YouTube sent far too much, so the answer was not used.');

  /// Thrown as an Error because the package retries every Exception.
  Never _refuse(AppFailure failure) {
    _refusal ??= failure;
    throw _Refused(_refusal!);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_refusal case final f?) _refuse(f);
    if (!isYouTubePage(request.url)) _refuse(_elsewhere);
    final r = await _follow(request);
    final landed = r is http.BaseResponseWithUrl ? (r as http.BaseResponseWithUrl).url : request.url;
    if (landed.path.startsWith('/sorry/') ||
        landed.host.startsWith('consent.') ||
        landed.host.startsWith('accounts.')) {
      _refuse(_check);
    }
    if (!isYouTubePage(landed)) _refuse(_elsewhere);
    // About one video, not about this app.
    final aboutVideo = request.url.path == '/oembed' && r.statusCode != 429;
    if (const {401, 403, 429}.contains(r.statusCode) && !aboutVideo) _refuse(statusFailure('YouTube', r.statusCode));
    if (r.statusCode != 200 || request.url.path != '/watch') return _copy(r, _limited(r.stream));
    final bytes = await http.ByteStream(_limited(r.stream)).toBytes();
    final page = utf8.decode(bytes, allowMalformed: true);
    if (RegExp(r'"playabilityStatus"\s*:\s*\{\s*"status"\s*:\s*"LOGIN_REQUIRED"').hasMatch(page)) _refuse(_check);
    return _copy(r, Stream.value(bytes));
  }

  /// Goes along when YouTube moved a page, but not to Google's check for robots. That one is a refusal, and a client
  /// that follows it is sent back and forth between the two.
  Future<http.StreamedResponse> _follow(http.BaseRequest request) async {
    request.followRedirects = false;
    var r = await _inner.send(request);
    for (var moves = 0; r.isRedirect || const {301, 302, 303, 307, 308}.contains(r.statusCode); moves++) {
      final to = Uri.tryParse(r.headers['location'] ?? '');
      if (to == null) _refuse(_elsewhere);
      final next = (r.request?.url ?? request.url).resolveUri(to);
      final google = next.host == 'google.com' || next.host.endsWith('.google.com');
      if (google || next.queryParametersAll.containsKey('google_abuse') || next.host.startsWith('consent.') || moves == 3) {
        _refuse(_check);
      }
      if (!isYouTubePage(next) || request.method != 'GET') _refuse(_elsewhere);
      await r.stream.drain<void>().timeout(const Duration(seconds: 5), onTimeout: () {});
      r = await _inner.send(http.Request('GET', next)
        ..followRedirects = false
        ..headers.addAll(request.headers));
    }
    return r;
  }

  Stream<List<int>> _limited(Stream<List<int>> answer) {
    var length = 0;
    return answer.map((part) => (length += part.length) > _maxAnswer ? _refuse(_tooLong) : part);
  }

  static http.StreamedResponse _copy(http.StreamedResponse r, Stream<List<int>> body) => http.StreamedResponse(
        body,
        r.statusCode,
        request: r.request,
        headers: r.headers,
        reasonPhrase: r.reasonPhrase,
      );

  /// The shared client outlives the guard.
  @override
  void close() {}
}

class _Refused extends Error {
  _Refused(this.failure);
  final AppFailure failure;
  @override
  String toString() => '$failure';
}
