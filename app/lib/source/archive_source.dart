library;

import 'dart:math';

import 'package:http/http.dart' as http;

import '../core/contracts.dart';
import '../core/models.dart';
import 'source_base.dart';
import 'source_http.dart';

/// Internet Archive. A search finds items, usually whole albums, so each item's file list is
/// read and turned into songs. Track ids are `archive:<item>/<file name>`.
class ArchiveSource implements MusicSource, LinkOwner {
  ArchiveSource({http.Client? client}) : _http = SourceHttp('Internet Archive', client: client);

  static const _host = 'archive.org';
  static const _itemsPerSearch = 6;
  static const _music = 'collection:(netlabels OR audio_music OR opensource_audio) AND NOT subject:(podcast OR radio)';

  /// Best first; a song offered in several formats is listed once.
  static const _formats = ['mp3', 'ogg', 'm4a', 'flac'];

  final SourceHttp _http;

  @override
  String get key => 'archive';
  @override
  String get name => 'Internet Archive';
  @override
  bool get canDownload => true;

  @override
  Future<List<Track>> search(String query, {int limit = 25}) async {
    // Letters, digits and marks only, so nothing typed can act as search syntax. Lower case
    // keeps the words "and", "or" and "not" from being read as operators.
    final words = query.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true), ' ').trim();
    if (words.isEmpty || limit <= 0) return const [];
    final match = '(title:($words) OR creator:($words) OR subject:($words))';
    final items = {...await _find('$match AND $_music AND licenseurl:*creativecommons*')};
    if (items.length < _itemsPerSearch) items.addAll(await _find('$match AND $_music'));
    return _fromItems(items.take(_itemsPerSearch), limit);
  }

  @override
  bool ownsLink(Uri uri) => const {_host, 'www.$_host'}.contains(uri.host);

  @override
  Future<({String title, List<Track> tracks})> openLink(String link) async {
    final uri = parseLink(link);
    final path = uri == null || !ownsLink(uri) ? null : linkPath(uri);
    if (path == null || path.length < 2 || !const {'details', 'download', 'embed'}.contains(path[0])) {
      throw badLink('That is not a link to an Internet Archive item.');
    }
    final item = await _item(path[1]);
    if (item == null) throw badLink('Internet Archive has no music at that link.');
    if (path.length > 2) {
      final file = path.skip(2).join('/');
      final one = item.tracks.where((t) => t.id == '$key:${path[1]}/$file').toList();
      if (one.isNotEmpty) return (title: one.first.title, tracks: one);
    }
    if (item.tracks.isEmpty) {
      throw const AppFailure(FailureKind.unavailable, 'That Internet Archive item has no songs that can be played.');
    }
    return (title: item.title, tracks: item.tracks);
  }

  /// More from the same creator, then the same subject, then the rest of the same item.
  @override
  Future<List<Track>> related(Track seed) async {
    final id = nativeIdOf(key, seed.id).split('/').first;
    final item = await _item(id);
    if (item == null) return const [];
    for (final (field, value) in [('creator', item.creator), ('subject', item.subject)]) {
      final phrase = value?.replaceAll(RegExp(r'["\\]'), ' ').trim() ?? '';
      if (phrase.isEmpty) continue;
      final ids = (await _find('$field:"$phrase" AND $_music')).where((i) => i != id);
      final tracks = await _fromItems(ids.take(3), 25);
      if (tracks.isNotEmpty) return tracks;
    }
    return item.tracks.where((t) => t.id != seed.id).toList();
  }

  @override
  Future<AudioStreamRef> resolveAudio(String trackId) async {
    final id = nativeIdOf(key, trackId);
    if (!id.contains('/')) throw const AppFailure(FailureKind.unavailable, 'This song could not be found.');
    final url = Uri(scheme: 'https', host: _host, pathSegments: ['download', ...id.split('/')]);
    final audio = await _http.probeAudio(url);
    // The Archive does not say the bitrate here; 0 means unknown.
    return AudioStreamRef(url: url, mimeType: audio.mimeType, contentLength: audio.length, bitrate: 0);
  }

  @override
  Stream<List<int>> readAudio(AudioStreamRef ref, {int start = 0, int? end}) =>
      _http.readAudio(ref.url, start: start, end: end, headers: ref.headers);

  @override
  void close() => _http.close();

  Future<List<String>> _find(String query) async {
    final json = await _http.getJson(Uri.https(_host, '/advancedsearch.php', {
      'q': '$query AND mediatype:audio AND NOT access-restricted-item:true',
      'fl[]': 'identifier',
      'rows': '$_itemsPerSearch',
      'output': 'json',
    }));
    final response = json['response'];
    if (response is! Map) return const [];
    return objectsIn(response['docs']).map((d) => textOf(d['identifier'])).nonNulls.toList();
  }

  /// Reads the items at the same time and shares [limit] between them. One bad item is skipped;
  /// the search fails only when every item does.
  Future<List<Track>> _fromItems(Iterable<String> ids, int limit) async {
    AppFailure? failure;
    final items = await Future.wait(ids.map((id) async {
      try {
        return (await _item(id))?.tracks ?? const <Track>[];
      } on AppFailure catch (e) {
        failure = e;
        return null;
      }
    }));
    final albums = items.nonNulls.where((t) => t.isNotEmpty).toList();
    if (albums.isEmpty) {
      if (failure != null && items.every((i) => i == null)) throw failure!;
      return const [];
    }
    // Take one song from each album in turn to decide the counts, then keep albums together.
    final counts = List.filled(albums.length, 0);
    var left = min(limit, albums.fold(0, (n, a) => n + a.length));
    for (var i = 0; left > 0; i = (i + 1) % albums.length) {
      if (counts[i] < albums[i].length) {
        counts[i]++;
        left--;
      }
    }
    return [for (final (i, a) in albums.indexed) ...a.take(counts[i])];
  }

  /// Null when the item does not exist, is not audio or is not open to everyone.
  Future<({String title, String? creator, String? subject, List<Track> tracks})?> _item(String id) async {
    final json = await _http.getJson(Uri(scheme: 'https', host: _host, pathSegments: ['metadata', id]));
    final meta = json['metadata'];
    if (meta is! Map ||
        json['is_dark'] == true ||
        !const {'audio', 'etree'}.contains(meta['mediatype']) ||
        '${meta['access-restricted-item']}' == 'true') {
      return null;
    }
    final title = textOf(meta['title']) ?? id;
    final creator = textOf(meta['creator']);
    final subject = meta['subject'];
    final firstSubject = textOf(subject is List ? subject.firstOrNull : subject)?.split(RegExp('[;,]')).first.trim();
    final license = _license(textOf(meta['licenseurl']));

    // Versions of one song share the original's name, minus the extension and quality suffix.
    final songs = <String, List<Map<String, Object?>>>{};
    for (final f in objectsIn(json['files'])) {
      final name = textOf(f['name']);
      if (name == null || !_formats.contains(_extension(name)) || '${f['private']}' == 'true') continue;
      final original = textOf(f['original']);
      final from = original != null && RegExp(r'\.\w{2,5}$').hasMatch(original) ? original : name;
      songs.putIfAbsent(_stem(from).toLowerCase(), () => []).add(f);
    }

    final tracks = <({String folder, int number, String name, Track track})>[];
    for (final versions in songs.values) {
      versions.sort((a, b) => _rank(a).compareTo(_rank(b)));
      final name = textOf(versions.first['name'])!;
      // Copies often lack the tags that the original carries.
      String? tag(String field) => versions.map((f) => textOf(f[field])).nonNulls.firstOrNull;
      final slash = name.lastIndexOf('/');
      tracks.add((
        folder: slash < 0 ? '' : name.substring(0, slash),
        number: int.tryParse(tag('track')?.split('/').first.trim() ?? '') ?? 9999,
        name: name,
        track: Track(
          id: '$key:$id/$name',
          title: tag('title') ?? _titleFrom(name),
          artist: tag('artist') ?? tag('creator') ?? creator ?? 'Unknown artist',
          duration: versions.map((f) => _length(textOf(f['length']))).firstWhere(
                (d) => d > Duration.zero,
                orElse: () => Duration.zero,
              ),
          album: tag('album') ?? title,
          artUrl: '${Uri(scheme: 'https', host: _host, pathSegments: ['services', 'img', id])}',
          link: '${Uri(scheme: 'https', host: _host, pathSegments: ['details', id])}',
          license: license,
        ),
      ));
    }
    tracks.sort((a, b) {
      final folder = a.folder.compareTo(b.folder);
      if (folder != 0) return folder;
      final number = a.number.compareTo(b.number);
      return number != 0 ? number : a.name.compareTo(b.name);
    });
    return (title: title, creator: creator, subject: firstSubject, tracks: [for (final t in tracks) t.track]);
  }

  static String _extension(String name) => name.substring(name.lastIndexOf('.') + 1).toLowerCase();

  static String _stem(String name) =>
      name.replaceFirst(RegExp(r'\.\w{2,5}$'), '').replaceFirst(RegExp(r'_(64kb|128kb|vbr)$', caseSensitive: false), '');

  static int _rank(Map<String, Object?> file) {
    final name = '${file['name']}'.toLowerCase();
    final low = name.contains('_64kb.') || '${file['format']}'.startsWith('64Kbps');
    return _formats.indexOf(_extension(name)) * 2 + (low ? 1 : 0);
  }

  /// '01 - My_Song.mp3' becomes 'My Song'. A name that is only a number stays as it is.
  static String _titleFrom(String name) {
    final base = _stem(name.split('/').last).replaceAll('_', ' ').trim();
    final short = base.replaceFirst(RegExp(r'^\d{1,3}\s*[-. ]\s*'), '').trim();
    return short.isEmpty ? base : short;
  }

  /// Seconds ('231.5') or clock time ('3:51', '1:02:03').
  static Duration _length(String? text) {
    var seconds = 0.0;
    for (final part in (text ?? '').split(':')) {
      final n = double.tryParse(part);
      if (n == null || !n.isFinite || n < 0) return Duration.zero;
      seconds = seconds * 60 + n;
    }
    return Duration(milliseconds: (seconds * 1000).round());
  }

  static String? _license(String? url) {
    if (url == null) return null;
    final cc = RegExp(r'creativecommons\.org/licenses/(by[a-z-]*)/([\d.]+)').firstMatch(url);
    if (cc != null) return 'CC ${cc[1]!.toUpperCase()} ${cc[2]}';
    if (url.contains('creativecommons.org/publicdomain/zero')) return 'CC0';
    if (url.contains('creativecommons.org') && url.contains('publicdomain')) return 'Public domain';
    return url;
  }
}
