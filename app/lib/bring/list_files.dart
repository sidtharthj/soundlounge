/// Reads playlists out of a file the user picked: what Google and Spotify hand out, what the usual playlist tools
/// write, and plain lists of songs. What a file is follows from its content. Its name only settles doubts.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../core/models.dart';
import '../data/codec.dart';
import '../source/source_http.dart';
import '../source/youtube_source.dart' show isYouTubePage;
import 'wanted.dart';

const _mb = 1024 * 1024;
const _maxFile = 200 * _mb;

/// Of one file outside a zip or inside it. As text, no playlist comes near this.
const _maxText = 20 * _mb;
const _maxUnpacked = 100 * _mb;
const _maxEntries = 2000;

/// Names in a zip cost next to nothing to pass over, and a full export from Google has very many.
const _maxNames = 200000;

const _maxLists = 500;
const _maxSongs = 5000;
const _maxLines = 20000;
const _maxCells = 200;
const _maxWords = 200;

final _known = RegExp(r'\.(csv|tsv|json|txt|m3u8?)$', caseSensitive: false);

/// Every playlist in the file, in its order. Throws [AppFailure] only, also when there is none.
/// A full export can take seconds, so this belongs in an isolate of its own.
List<WantedList> readLists(String fileName, Uint8List bytes) {
  const tooLarge = AppFailure(FailureKind.storage, 'That file is too large.');
  if (bytes.length > _maxFile) throw tooLarge;
  final zip = _startsWith(bytes, const [0x50, 0x4B, 3, 4]);
  if (!zip && bytes.length > _maxText) throw tooLarge;
  Object? cause;
  try {
    final lists = (zip ? _unzip(bytes) : _read(fileName, bytes)).take(_maxLists).toList();
    if (lists.isNotEmpty) return lists;
  } catch (e) {
    cause = e;
  }
  throw AppFailure(FailureKind.badLink, 'There are no playlists in that file.', cause);
}

/// One song a line, as 'Artist - Title' or a link to a YouTube video. Null when [text] is no list of songs.
WantedList? readSongLines(String text, {String title = 'Pasted songs'}) {
  if (_isBinary(text) || _html.hasMatch(text)) return null;
  final lines = LineSplitter.split(text).take(_maxLines + 1).toList();
  if (lines.length > _maxLines) return null;
  final list = _Maker(title);
  for (final line in lines) {
    final words = cleanText(line.trim()).trim().replaceFirst(_number, '').trim();
    if (words.isEmpty) continue;
    final id = _videoId(words);
    if (id != null) {
      list.add(WantedSong(videoId: id));
    } else if (_isLink(words)) {
      list.leftOut++; // an address says nothing about the song behind it
    } else {
      list.add(_named(words));
    }
  }
  return list.done();
}

/// Collects one playlist within the limits.
class _Maker {
  _Maker(String title) : title = _clean(title);
  final String title;
  final _songs = <WantedSong>[];
  final _seen = <Object>{};
  var leftOut = 0;

  void add(WantedSong s) {
    if (s.title.isEmpty && s.videoId == null) {
      leftOut++;
      return;
    }
    final key = (s.title, s.artist, s.duration, s.videoId);
    if (_seen.contains(key)) return;
    if (_songs.length == _maxSongs) {
      leftOut++;
      return;
    }
    _seen.add(key);
    _songs.add(s);
  }

  WantedList? done() => _songs.isEmpty
      ? null
      : WantedList(title: title.isEmpty ? 'Playlist' : title, songs: List.unmodifiable(_songs), leftOut: leftOut);
}

// Files

/// The directory is walked by hand, because the package's own decoder unpacks some entries while it only lists them.
/// An entry never unpacks to more than it declares: the package stops there.
Iterable<WantedList> _unzip(Uint8List bytes) {
  final lists = <WantedList>[];
  var names = 0, entries = 0, unpacked = 0;
  try {
    for (final header in ZipDirectory().headers(InputMemoryStream(bytes))) {
      if (++names > _maxNames || lists.length >= _maxLists) break;
      final size = header.uncompressedSize;
      if (!_known.hasMatch(header.filename) || size <= 0 || size > _maxText) continue;
      // Counted before unpacking, so that damaged entries use up the allowance too.
      if (++entries > _maxEntries || (unpacked += size) > _maxUnpacked) break;
      try {
        final file = header.file!
          ..verify = true
          ..throwOnError = true;
        // What these exports use. The other methods can ask for a lot of memory by themselves.
        if (file.compressionMethod != CompressionType.deflate && file.compressionMethod != CompressionType.none) continue;
        // An entry stored as it is can be longer than it says.
        if (file.length > _maxText) continue;
        lists.addAll(_read(header.filename, file.getStream().toUint8List(), zipped: true));
      } catch (_) {
        // One damaged entry does not cost the others.
      }
    }
  } catch (_) {
    // The directory breaks off here. What came before it still counts.
  }
  return lists;
}

/// [zipped] is for files the user did not point at: those have to look like a playlist beyond doubt, since an
/// export also holds notes, places and instructions.
List<WantedList> _read(String path, Uint8List bytes, {bool zipped = false}) {
  final text = _decode(bytes);
  if (_isBinary(text) || _html.hasMatch(text)) return const [];
  final kind = _known.firstMatch(path)?[1]!.toLowerCase();
  final file = path.split(RegExp(r'[/\\]')).last.replaceFirst(_known, '');
  final title = file.replaceAll('_', ' ');
  final start = text.trimLeft();

  if (kind == 'json' || start.startsWith('{') || start.startsWith('[')) {
    final lists = _json(text, title);
    if (lists.isNotEmpty || kind == 'json' || start.startsWith('{')) return lists;
  }
  if (kind == 'm3u' || kind == 'm3u8' || start.startsWith('#EXT')) return [?_m3u(text, title)];

  final table = kind == 'csv' || kind == 'tsv';
  final rows = _rows(text, _delimiter(start));
  final lists = _table(rows, title, needArtist: zipped || !table);
  if (lists != null) return lists;
  final videos = _takeout(rows, file);
  if (videos != null || table) return [?videos];

  final list = readSongLines(text, title: title);
  if (list == null) return const [];
  final vague = list.songs.where((s) => s.videoId == null && s.artist.isEmpty).length;
  return zipped && vague * 2 > list.songs.length ? const [] : [list];
}

// Tables

final _videosEnd = RegExp(r'[-\s]v[ií]d[eé]os$', caseSensitive: false);

/// With the zone, which Google always writes and other tables rarely do.
final _moment = RegExp(r'^\d{4}-\d\d-\d\d[T ]\d\d:\d\d(:\d\d(\.\d+)?)?\s*(Z|UTC|[+-]\d\d:?\d\d)$');

/// A made-up id practically never looks like this.
final _word = RegExp(r'^([A-Za-z][a-z-]*|[A-Z-]+)$');

/// A playlist from Google Takeout. The names of its columns are in the user's language, so the rows are known by what
/// is in them. Anything else, such as the facts older files begin with, is passed over.
WantedList? _takeout(Iterable<List<String>> rows, String file) {
  final name = file.replaceFirst(_videosEnd, '');
  final list = _Maker(name.trim().isEmpty ? file : name);
  var made = false;
  for (final row in rows) {
    if (row.length < 2) continue;
    final id = row[0].trim();
    if (!isYouTubeId(id) || !_moment.hasMatch(row[1].trim())) continue;
    made = made || !_word.hasMatch(id);
    list.add(WantedSong(videoId: id));
  }
  return made ? list.done() : null; // only words means it was some other table with dates
}

final _besidesNames = RegExp(r'[^\p{L}\p{N}]', unicode: true);

/// A table with named columns. Null when it has none that name a song.
List<WantedList>? _table(Iterable<List<String>> rows, String file, {required bool needArtist}) {
  List<String>? names;
  var title = -1, artist = -1, duration = -1, playlist = -1;
  final lists = <String, _Maker>{};
  for (final row in rows) {
    if (row.every((cell) => cell.trim().isEmpty)) continue;
    if (names == null) {
      names = [for (final cell in row) cell.toLowerCase().replaceAll(_besidesNames, '')];
      int column(List<String> wanted) => wanted.map(names!.indexOf).firstWhere((i) => i >= 0, orElse: () => -1);
      title = column(const ['trackname', 'songtitle', 'title', 'song', 'name', 'track']);
      artist = column(const ['artistnames', 'artistname', 'artistname1', 'artists', 'artist']);
      duration = column(const ['durationms', 'trackdurationms']);
      playlist = column(const ['playlistname', 'playlist']);
      if (title < 0) return null;
      // Without an artist it may be a table of people, or of the playlists themselves.
      final doubtful = names[title] == 'name' || names.contains('playlistid') || names.contains('channelid');
      if (artist < 0 && (needArtist || doubtful)) return null;
      continue;
    }
    String cell(int column) => column >= 0 && column < row.length ? _clean(row[column]) : '';
    final of = cell(playlist).isEmpty ? _clean(file) : cell(playlist);
    if (!lists.containsKey(of) && lists.length == _maxLists) continue;
    (lists[of] ??= _Maker(of)).add(WantedSong(
      title: cell(title),
      artist: cell(artist).split(';').map((a) => a.trim()).where((a) => a.isNotEmpty).join(', '),
      duration: _duration(double.tryParse(cell(duration))),
    ));
  }
  return names == null ? null : [...lists.values.map((l) => l.done()).nonNulls];
}

/// The one the first line has most of.
String _delimiter(String text) {
  final header = text.substring(0, _lineEnd(text, 0));
  var best = ',';
  for (final d in const [';', '\t']) {
    if (d.allMatches(header).length > best.allMatches(header).length) best = d;
  }
  return best;
}

int _lineEnd(String text, int at) {
  while (at < text.length && text.codeUnitAt(at) != 10 && text.codeUnitAt(at) != 13) {
    at++;
  }
  return at;
}

/// One row at a time, so a long table is never in memory as cells.
Iterable<List<String>> _rows(String text, String delimiter) sync* {
  final split = delimiter.codeUnitAt(0);
  var row = <String>[];
  var at = 0;
  while (at < text.length) {
    var cell = '';
    if (text.startsWith('"', at)) {
      final quoted = StringBuffer();
      at++;
      while (true) {
        final end = text.indexOf('"', at);
        quoted.write(text.substring(at, end < 0 ? text.length : end));
        at = end < 0 ? text.length : end + 1;
        if (end < 0 || !text.startsWith('"', at)) break;
        quoted.write('"');
        at++;
      }
      cell = quoted.toString();
    }
    final from = at;
    var unit = 0;
    while (at < text.length && (unit = text.codeUnitAt(at)) != split && unit != 10 && unit != 13) {
      at++;
    }
    cell += text.substring(from, at);
    if (row.length < _maxCells) row.add(cell);
    if (at < text.length && unit != split) {
      yield row;
      row = [];
      if (unit == 13 && text.startsWith('\n', at + 1)) at++;
    }
    at++;
  }
  if (row.isNotEmpty) yield row;
}

// Spotify

/// Lists within lists by the million take far more memory than their text, and no playlist looks like that.
bool _isDeep(String text) {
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

/// Spotify describes these files in passing only, so whatever is not as expected is passed over.
List<WantedList> _json(String text, String file) {
  final Object? json;
  try {
    if (_isDeep(text)) return const [];
    json = jsonDecode(text);
  } on FormatException {
    return const [];
  }
  if (json is! Map) return const [];
  final lists = <WantedList>[];

  if (json['tracks'] case final List tracks) {
    final list = _Maker('Liked on Spotify');
    for (final t in tracks) {
      list.add(t is Map ? _spotifySong(t['track'], t['artist']) : const WantedSong());
    }
    lists.addAll([?list.done()]);
  }
  if (json['playlists'] case final List playlists) {
    for (final p in playlists) {
      if (p is! Map) continue;
      final (name, items) = (p['name'], p['items']);
      if (items is! List) continue;
      final list = _Maker(name is String ? name : file);
      for (final item in items) {
        final track = item is Map ? item['track'] : null;
        list.add(track is Map ? _spotifySong(track['trackName'], track['artistName']) : const WantedSong());
      }
      lists.addAll([?list.done()]);
    }
  }
  return lists;
}

/// Without a title when there is none to be had, which counts as left out.
WantedSong _spotifySong(Object? title, Object? artist) =>
    WantedSong(title: title is String ? _clean(title) : '', artist: artist is String ? _clean(artist) : '');

// Lines

final _info = RegExp(r'^#EXTINF:\s*(-?\d+(?:\.\d+)?)?[^,]*,(.*)$', caseSensitive: false);

WantedList? _m3u(String text, String title) {
  final list = _Maker(title);
  WantedSong? told; // by the line above, about the address that follows
  for (final line in LineSplitter.split(text)) {
    final words = cleanText(line.trim()).trim();
    if (words.isEmpty) continue;
    if (_info.firstMatch(words) case final info?) {
      if (told != null) list.add(told);
      final song = _named(info[2]!.trim());
      final seconds = double.tryParse(info[1] ?? '');
      told = WantedSong(
        title: song.title,
        artist: song.artist,
        duration: _duration(seconds == null ? null : seconds * 1000),
      );
    } else if (!words.startsWith('#')) {
      final song = told ?? const WantedSong();
      told = null;
      list.add(WantedSong(
          title: song.title, artist: song.artist, duration: song.duration, videoId: _videoId(words)));
    }
  }
  if (told != null) list.add(told);
  return list.done();
}

/// '12.' or '12)' in front, but not the start of a number such as 7.5.
final _number = RegExp(r'^\d{1,5}(\)|\.(?=\D))');

/// A dash, short or long, with room around it. Without the room it belongs to a name.
final _dash = RegExp(r'\s[-\u2013\u2014]+\s');

/// 'Artist - Title', or a title alone.
WantedSong _named(String words) {
  final dash = _dash.firstMatch(words);
  return dash == null
      ? WantedSong(title: _clean(words))
      : WantedSong(artist: _clean(words.substring(0, dash.start)), title: _clean(words.substring(dash.end)));
}

bool _onYouTube(Uri uri) => isYouTubePage(uri.replace(scheme: 'https'));

bool _isLink(String words) {
  final uri = parseLink(words);
  return uri != null && (words.contains('://') || _onYouTube(uri));
}

String? _videoId(String words) {
  final uri = parseLink(words);
  final path = uri == null || !_onYouTube(uri) ? null : linkPath(uri);
  final id = switch (path) {
    [final id, ...] when uri!.host == 'youtu.be' => id,
    ['watch', ...] => uri!.queryParameters['v'],
    ['shorts' || 'live' || 'embed', final id, ...] => id,
    _ => null,
  };
  return id != null && isYouTubeId(id) ? id : null;
}

// Text

String _clean(String s) {
  s = cleanText(s.trim()).trim();
  return s.length <= _maxWords ? s : s.characters.take(_maxWords).toString().trimRight();
}

/// Zero, which is 'not known', for anything that is no length of a song.
Duration _duration(double? ms) =>
    ms != null && ms > 0 && ms < Duration.millisecondsPerDay ? Duration(milliseconds: ms.round()) : Duration.zero;

final _html = RegExp(r'^\s*<[!?a-z]|<(html|head|body)[\s>]', caseSensitive: false);

/// More than a stray control character, or a zero, which no text has.
bool _isBinary(String text) {
  var odd = 0;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0) return true;
    if (c < 32 && c != 9 && c != 10 && c != 12 && c != 13) odd++;
  }
  return odd * 100 > text.length;
}

bool _startsWith(Uint8List bytes, List<int> start) =>
    bytes.length >= start.length && Iterable<int>.generate(start.length).every((i) => bytes[i] == start[i]);

/// 0x80 to 0x9F in the old Windows letters.
const _oldWindows = '\u20AC\uFFFD\u201A\u0192\u201E\u2026\u2020\u2021\u02C6\u2030\u0160\u2039\u0152\uFFFD\u017D\uFFFD'
    '\uFFFD\u2018\u2019\u201C\u201D\u2022\u2013\u2014\u02DC\u2122\u0161\u203A\u0153\uFFFD\u017E\u0178';

String _decode(Uint8List bytes) {
  final little = _startsWith(bytes, const [0xFF, 0xFE]);
  if (little || _startsWith(bytes, const [0xFE, 0xFF])) {
    final data = ByteData.sublistView(bytes);
    final units = Uint16List(bytes.length ~/ 2 - 1);
    for (var i = 0; i < units.length; i++) {
      units[i] = data.getUint16(i * 2 + 2, little ? Endian.little : Endian.big);
    }
    return String.fromCharCodes(units);
  }
  final text = utf8.decode(bytes, allowMalformed: true); // drops the mark at the start by itself
  // Spreadsheets on Windows and old M3U files are not in UTF-8. A single broken letter does not make a file one of them.
  var broken = 0, whole = 0;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c == 0xFFFD) {
      broken++;
    } else if (c > 0x7F) {
      whole++;
    }
  }
  if (broken <= whole) return text;
  return String.fromCharCodes(Uint16List.fromList(bytes)
    ..setAll(0, bytes.map((b) => b >= 0x80 && b < 0xA0 ? _oldWindows.codeUnitAt(b - 0x80) : b)));
}
