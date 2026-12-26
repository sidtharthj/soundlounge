import 'package:flutter/widgets.dart' show StringCharacters;

import '../core/models.dart';
import 'tape_rules.dart';

/// JSON for stored items, and strict parsing for data that came from somebody else.
/// Parsers throw [FormatException] or [TypeError]; callers turn that into an [AppFailure].
/// A mixtape leaves out the songs for which `track` returns null.

const _maxText = 1000;
const _maxId = 64;
final _id = RegExp(r'^[a-z][a-z0-9]{0,31}:.+$', dotAll: true);
final _youTubeId = RegExp(r'^[\w-]{11}$');
final _control = RegExp(r'[\u0000-\u001f\u007f-\u009f\u2028\u2029]+');
final _controlExceptBreaks = RegExp(r'[\u0000-\u0009\u000b-\u001f\u007f-\u009f\u2028\u2029]+');

/// Marks that turn the order of the text around them, also outside the title they came in.
final _reordering = RegExp(r'[\u202a-\u202e\u2066-\u2069]');

bool isTrackId(String id) => _id.hasMatch(id);
bool isYouTubeId(String id) => _youTubeId.hasMatch(id);

String youTubePage(String id) => 'https://www.youtube.com/watch?v=$id';
String youTubeCover(String id) => 'https://img.youtube.com/vi/$id/hqdefault.jpg';

/// Reads a track this app stored itself.
Track storedTrack(Object? json) {
  final t = Track.fromJson((json as Map).cast<String, Object?>());
  if (!isTrackId(t.id) || t.duration.isNegative) throw const FormatException('bad track');
  return t;
}

/// Reads a track from a share code or a backup file. Addresses in there are never used: a cover or
/// page somewhere else would tell its owner who opened the mixtape. They are made from the id instead.
Track foreignTrack(Object? json) {
  final t = storedTrack(json);
  if (t.id.length > _maxText || t.duration > const Duration(days: 365)) {
    throw const FormatException('track out of range');
  }
  if (t.isYouTube && !isYouTubeId(t.nativeId)) throw const FormatException('bad YouTube id');
  return Track(
    id: t.id,
    title: cleanText(t.title),
    artist: cleanText(t.artist),
    duration: t.duration,
    album: t.album == null ? null : cleanText(t.album!),
    artUrl: t.isYouTube && t.artUrl != null ? youTubeCover(t.nativeId) : null,
    link: t.isYouTube && t.link != null ? youTubePage(t.nativeId) : null,
    license: t.license == null ? null : cleanText(t.license!),
  );
}

/// Lists within lists by the million take far more memory than their text, and nothing of ours looks like that.
bool isDeep(String text) {
  var depth = 0, quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (quoted) {
      if (c == 0x5c) i++; // whatever follows a backslash does not end the text
      if (c == 0x22) quoted = false;
    } else if (c == 0x22) {
      quoted = true;
    } else if (c == 0x5b || c == 0x7b) {
      if (++depth > 50) return true;
    } else if (c == 0x5d || c == 0x7d) {
      depth--;
    }
  }
  return false;
}

/// Shortens very long text, replaces control characters, drops [_reordering] marks, and replaces broken
/// surrogate pairs, which Flutter refuses to draw. Line breaks survive only when [multiline] is set.
String cleanText(String s, {bool multiline = false}) {
  if (s.length > _maxText) s = s.substring(0, _maxText);
  s = s.replaceAll(multiline ? _controlExceptBreaks : _control, ' ').replaceAll(_reordering, '');
  return String.fromCharCodes(s.runes.map((r) => r >= 0xD800 && r <= 0xDFFF ? 0xFFFD : r));
}

/// [s] as the name of a mixtape: cleaned, and cut between two characters when it is too long.
String tapeTitle(String s) {
  s = cleanText(s).trim();
  if (s.length > maxTapeTitle) {
    var end = 0;
    for (final c in s.characters) {
      if (end + c.length > maxTapeTitle) break;
      end += c.length;
    }
    s = s.substring(0, end).trimRight();
  }
  return s.isEmpty ? 'Untitled mixtape' : s;
}

Map<String, Object?> trackToJson(Track t) => t.toJson();

/// Without the path of the user's own file, which can hold the user's name. It is of no use elsewhere.
Map<String, Object?> trackToBackup(Track t) => t.isFile ? (t.toJson()..remove('link')) : t.toJson();

typedef PackTrack = Map<String, Object?> Function(Track t);

Map<String, Object?> tapeToJson(Mixtape m, [PackTrack track = trackToJson]) => {
      'id': m.id,
      'title': m.title,
      'note': m.note,
      'label': m.labelColor,
      'created': m.createdAt.microsecondsSinceEpoch,
      'a': [...m.sideA.map(track)],
      'b': [...m.sideB.map(track)],
    };

String _ownId(Object? json) {
  final id = json! as String;
  if (id.isEmpty || id.length > _maxId) throw const FormatException('bad id');
  return id;
}

DateTime _date(Object? json) {
  final created = json! as int;
  if (created.abs() > 8000000000000000) throw const FormatException('bad date');
  return DateTime.fromMicrosecondsSinceEpoch(created);
}

Mixtape tapeFromJson(Object? json, Track? Function(Object?) track) {
  final j = (json as Map).cast<String, Object?>();
  return Mixtape(
    id: _ownId(j['id']),
    title: cleanText(j['title']! as String),
    note: cleanText(j['note']! as String, multiline: true),
    labelColor: j['label']! as int,
    createdAt: _date(j['created']),
    sideA: List.unmodifiable((j['a']! as List).map(track).nonNulls),
    sideB: List.unmodifiable((j['b']! as List).map(track).nonNulls),
  );
}

const _labels = 6;

/// Earlier versions had playlists: one list of songs without label or note. [number] is its place among them, so
/// that neighbours get different labels.
Mixtape tapeFromPlaylist(Object? json, Track? Function(Object?) track, int number) {
  final j = (json as Map).cast<String, Object?>();
  final (:a, :b) = Mixtape.halves((j['tracks']! as List).map(track).nonNulls);
  return Mixtape(
    id: _ownId(j['id']),
    title: tapeTitle(j['title']! as String),
    labelColor: number % _labels,
    createdAt: _date(j['created']),
    sideA: a,
    sideB: b,
  );
}
