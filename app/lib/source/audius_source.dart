library;

import 'package:http/http.dart' as http;

import '../core/contracts.dart';
import '../core/models.dart';
import '../data/downloads.dart' show TrackDownloadRule;
import 'source_base.dart';
import 'source_http.dart';

class AudiusSource implements MusicSource, LinkOwner, PerTrackDownload, TrackDownloadRule {
  AudiusSource({http.Client? client}) : _http = SourceHttp('Audius', client: client);

  final SourceHttp _http;

  /// What Audius said about each song seen since the app started: may a copy be kept?
  final _mayKeep = <String, bool>{};

  @override
  String get key => 'audius';
  @override
  String get name => 'Audius';

  /// True for the source as a whole; the artist decides per track, see [canDownloadTrack].
  @override
  bool get canDownload => true;

  Uri _api(List<String> path, [Map<String, String> query = const {}]) =>
      Uri.https('api.audius.co', '/v1/${path.map(Uri.encodeComponent).join('/')}', {
        ...query,
        'app_name': 'SoundLoungePocket',
      });

  @override
  Future<List<Track>> search(String query, {int limit = 25}) async {
    if (query.trim().isEmpty || limit <= 0) return const [];
    final json = await _http.getJson(_api(['tracks', 'search'], {'query': query.trim(), 'limit': '$limit'}));
    return _tracks(json['data']).take(limit).toList();
  }

  @override
  bool ownsLink(Uri uri) => const {'audius.co', 'www.audius.co'}.contains(uri.host);

  @override
  Future<({String title, List<Track> tracks})> openLink(String link) async {
    final uri = parseLink(link);
    final path = uri == null || !ownsLink(uri) ? null : linkPath(uri);
    final isList = path != null && path.length == 3 && const {'playlist', 'album'}.contains(path[1]);
    if (path == null || !(isList || path.length == 2)) {
      throw badLink('That is not a link to an Audius song, album or playlist.');
    }
    final Object? found;
    try {
      final page = Uri(scheme: 'https', host: 'audius.co', pathSegments: path);
      final data = (await _http.getJson(_api(['resolve'], {'url': '$page'})))['data'];
      found = data is List ? data.firstOrNull : data;
    } on AppFailure catch (e) {
      if (e.cause == 404 || e.cause == 400) throw badLink('Audius has nothing at that link.');
      rethrow;
    }
    if (found is! Map<String, Object?>) throw badLink('Audius has nothing at that link.');
    if (!isList) {
      final track = _track(found);
      if (track == null) throw const AppFailure(FailureKind.unavailable, 'This song cannot be played on Audius.');
      return (title: track.title, tracks: [track]);
    }
    final id = textOf(found['id']);
    if (id == null) throw badLink('Audius has nothing at that link.');
    final tracks = _tracks((await _http.getJson(_api(['playlists', id, 'tracks'])))['data']).toList();
    if (tracks.isEmpty) {
      throw const AppFailure(FailureKind.unavailable, 'Nothing on that Audius list can be played.');
    }
    return (title: textOf(found['playlist_name']) ?? 'Audius playlist', tracks: tracks);
  }

  /// Audius's own suggestions, then the artist's other tracks, then trending in the same genre.
  @override
  Future<List<Track>> related(Track seed) async {
    final id = nativeIdOf(key, seed.id);
    Future<List<Track>> list(List<String> path, [Map<String, String> query = const {}]) async {
      try {
        final json = await _http.getJson(_api(path, {...query, 'limit': '25'}));
        return _tracks(json['data']).where((t) => t.id != seed.id).toList();
      } on AppFailure catch (e) {
        if (e.kind == FailureKind.unavailable) return const []; // fall through to the next idea
        rethrow;
      }
    }

    final suggested = await list(['tracks', id, 'related']);
    if (suggested.isNotEmpty) return suggested;
    final raw = await _raw(id);
    final user = raw['user'];
    final userId = textOf(raw['user_id']) ?? (user is Map ? textOf(user['id']) : null);
    if (userId != null) {
      final others = await list(['users', userId, 'tracks']);
      if (others.isNotEmpty) return others;
    }
    final genre = textOf(raw['genre']);
    return list(['tracks', 'trending'], {'genre': ?genre});
  }

  @override
  Future<AudioStreamRef> resolveAudio(String trackId) async {
    // The permanent address is kept, not the signed one it redirects to, which expires.
    final url = _api(['tracks', nativeIdOf(key, trackId), 'stream']);
    final audio = await _http.probeAudio(url);
    return AudioStreamRef(
      url: url,
      mimeType: audio.mimeType,
      contentLength: audio.length,
      bitrate: 320000, // Audius transcodes everything to 320 kbps
    );
  }

  @override
  Stream<List<int>> readAudio(AudioStreamRef ref, {int start = 0, int? end}) =>
      _http.readAudio(ref.url, start: start, end: end, headers: ref.headers);

  /// Asks Audius each time, because the artist can change the answer.
  @override
  Future<bool> canDownloadTrack(String trackId) async {
    nativeIdOf(key, trackId);
    _mayKeep.remove(trackId);
    _track(await _raw(nativeIdOf(key, trackId)));
    return _mayKeep[trackId] ?? false;
  }

  /// Answers from what was already seen. A song not seen since the app started is refused until
  /// [canDownloadTrack] has asked about it.
  @override
  String? whyNotDownload(Track track) => switch (_mayKeep[track.id]) {
        true => null,
        false => 'The artist does not allow this song to be saved.',
        null => 'Audius has not confirmed that this song may be saved, so find it again and retry.',
      };

  @override
  void close() => _http.close();

  Future<Map<String, Object?>> _raw(String id) async {
    final data = (await _http.getJson(_api(['tracks', id])))['data'];
    if (data is Map<String, Object?>) return data;
    throw const AppFailure(FailureKind.unavailable, 'Audius could not find this song.');
  }

  Iterable<Track> _tracks(Object? data) => objectsIn(data).map(_track).nonNulls.toSet();

  /// Null when the track is gated, hidden, removed or missing its basics.
  Track? _track(Map<String, Object?> j) {
    final id = textOf(j['id']);
    final title = textOf(j['title']);
    final access = j['access'];
    if (id == null ||
        title == null ||
        j['is_streamable'] == false ||
        j['is_available'] == false ||
        j['is_stream_gated'] == true ||
        j['is_delete'] == true ||
        j['is_unlisted'] == true ||
        (access is Map && access['stream'] == false)) {
      return null;
    }
    _mayKeep['$key:$id'] = j['is_downloadable'] == true &&
        j['is_download_gated'] != true &&
        !(access is Map && access['download'] == false);
    final user = j['user'];
    final art = j['artwork'];
    final album = j['album_backlink'];
    final permalink = textOf(j['permalink']);
    final seconds = j['duration'];
    return Track(
      id: '$key:$id',
      title: title,
      artist: (user is Map ? textOf(user['name']) ?? textOf(user['handle']) : null) ?? 'Unknown artist',
      duration: Duration(milliseconds: seconds is num && seconds > 0 ? (seconds * 1000).round() : 0),
      album: album is Map ? textOf(album['playlist_name']) : null,
      artUrl: art is Map ? textOf(art['480x480']) ?? textOf(art['1000x1000']) ?? textOf(art['150x150']) : null,
      link: permalink == null ? null : 'https://audius.co$permalink',
      license: textOf(j['license']),
    );
  }
}
