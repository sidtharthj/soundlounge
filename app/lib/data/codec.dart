import '../core/models.dart';

/// JSON for stored items, and strict parsing for data that came from somebody else.
/// Parsers throw [FormatException] or [TypeError]; callers turn that into an [AppFailure].

const _maxText = 1000;
const _maxUrl = 4000;
final _id = RegExp(r'^[a-z][a-z0-9]{0,31}:.+$', dotAll: true);
final _control = RegExp(r'[\u0000-\u001f\u007f]+');
final _controlExceptBreaks = RegExp(r'[\u0000-\u0009\u000b-\u001f\u007f]+');

bool isTrackId(String id) => _id.hasMatch(id);

/// Reads a track this app stored itself.
Track storedTrack(Object? json) {
  final t = Track.fromJson((json as Map).cast<String, Object?>());
  if (!isTrackId(t.id) || t.duration.isNegative) throw const FormatException('bad track');
  return t;
}

/// Reads a track from a share code or a backup file. Links that are not web pages are dropped, so
/// they can never be opened or fetched. The path kept in the link of a `file:` track stays, but it
/// is only for display: the library opens files the user added here and nothing else.
Track foreignTrack(Object? json) {
  final t = storedTrack(json);
  if (t.source == 'spotify') {
    throw const AppFailure(FailureKind.badLink,
        'There are Spotify songs in this, and those cannot be brought in. Nothing was changed.');
  }
  if (t.id.length > _maxText || t.duration > const Duration(days: 365)) {
    throw const FormatException('track out of range');
  }
  return Track(
    id: t.id,
    title: cleanText(t.title),
    artist: cleanText(t.artist),
    duration: t.duration,
    album: t.album == null ? null : cleanText(t.album!),
    artUrl: _web(t.artUrl),
    link: t.source == 'file' ? t.link : _web(t.link),
    license: t.license == null ? null : cleanText(t.license!),
  );
}

/// Shortens very long text, replaces control characters, and replaces broken surrogate pairs, which
/// Flutter refuses to draw. Line breaks survive only when [multiline] is set.
String cleanText(String s, {bool multiline = false}) {
  if (s.length > _maxText) s = s.substring(0, _maxText);
  s = s.replaceAll(multiline ? _controlExceptBreaks : _control, ' ');
  return String.fromCharCodes(s.runes.map((r) => r >= 0xD800 && r <= 0xDFFF ? 0xFFFD : r));
}

String? _web(String? url) {
  if (url == null || url.length > _maxUrl) return null;
  final uri = Uri.tryParse(url);
  return uri != null && (uri.isScheme('https') || uri.isScheme('http')) && uri.host.isNotEmpty ? url : null;
}

Map<String, Object?> tapeToJson(Mixtape m) => {
      'id': m.id,
      'title': m.title,
      'note': m.note,
      'label': m.labelColor,
      'minutes': m.minutes,
      'created': m.createdAt.microsecondsSinceEpoch,
      'a': [for (final t in m.sideA) t.toJson()],
      'b': [for (final t in m.sideB) t.toJson()],
    };

Map<String, Object?> playlistToJson(Playlist l) => {
      'id': l.id,
      'title': l.title,
      'created': l.createdAt.microsecondsSinceEpoch,
      'tracks': [for (final t in l.tracks) t.toJson()],
    };

Playlist playlistFromJson(Object? json, Track Function(Object?) track) {
  final j = (json as Map).cast<String, Object?>();
  return Playlist(
    id: j['id']! as String,
    title: cleanText(j['title']! as String),
    createdAt: _date(j['created']),
    tracks: List.unmodifiable({...(j['tracks']! as List).map(track)}),
  );
}

DateTime _date(Object? json) {
  final created = json! as int;
  if (created.abs() > 8000000000000000) throw const FormatException('bad date');
  return DateTime.fromMicrosecondsSinceEpoch(created);
}

Mixtape tapeFromJson(Object? json, Track Function(Object?) track) {
  final j = (json as Map).cast<String, Object?>();
  return Mixtape(
    id: j['id']! as String,
    title: cleanText(j['title']! as String),
    note: cleanText(j['note']! as String, multiline: true),
    labelColor: j['label']! as int,
    minutes: j['minutes']! as int,
    createdAt: _date(j['created']),
    sideA: List.unmodifiable((j['a']! as List).map(track)),
    sideB: List.unmodifiable((j['b']! as List).map(track)),
  );
}
