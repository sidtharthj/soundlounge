import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'codec.dart';

typedef FileTags = ({String title, String artist, String? album, Duration duration});

const audioExtensions = {'.mp3', '.m4a', '.aac', '.flac', '.ogg', '.opus', '.wav'};

/// Longer tags are nearly all cover art; text past this point is ignored.
const _maxTag = 4 * 1024 * 1024;

/// No name is longer than this many bytes, whatever the frame says.
const _maxFrame = 16 * 1024;

/// Title and artist from an ID3v2 tag, falling back to the file name. Opens the file for reading only.
/// The duration is zero unless the tag states it.
Future<FileTags> readFileTags(File file) async {
  var tags = const <String, String>{};
  final raf = await file.open();
  try {
    final head = await raf.read(10);
    final size = id3Size(head);
    if (size > 0) tags = parseId3(head, await raf.read(size > _maxTag ? _maxTag : size));
  } catch (_) {
    // A broken tag is the same as no tag.
  } finally {
    await raf.close();
  }
  final name = parseFileName(cleanText(p.basenameWithoutExtension(file.path)));
  final ms = int.tryParse(tags['length'] ?? '') ?? 0;
  return (
    title: tags['title'] ?? name.title,
    artist: tags['artist'] ?? name.artist ?? 'Unknown artist',
    album: tags['album'],
    duration: Duration(milliseconds: ms >= 1000 && ms <= Duration.millisecondsPerDay ? ms : 0),
  );
}

/// Whether [file] begins like one of the kinds in [audioExtensions]. Players go by the content, not by the name, so a
/// prepared "song.mp3" could be a list that makes this device call any address, the home network's included, or reach
/// one of the many rarely used decoders of mpv, whose build for Windows is from 2023.
Future<bool> isSong(File file) async {
  final raf = await file.open();
  try {
    var at = 0;
    for (var tags = 0; tags < 20; tags++) {
      await raf.setPosition(at);
      final head = await raf.read(12);
      // Players look behind these tags too.
      if (head.length < 10 || head[0] != 0x49 || head[1] != 0x44 || head[2] != 0x33) return _beginsSong(head);
      at += 10 + _syncSafe(head, 6) + (head[5] & 0x10 != 0 ? 10 : 0);
    }
    return false;
  } finally {
    await raf.close();
  }
}

bool _beginsSong(List<int> head) {
  // Nothing there, or an MP3 with space in front.
  if (head.every((b) => b == 0)) return true;
  if (head.length < 4) return false;
  // The sync word of MP3 and AAC. 0xfffe marks a text.
  if (head[0] == 0xff && head[1] >= 0xe0 && head[1] != 0xfe) return true;
  final word = String.fromCharCodes(head);
  if (const ['fLaC', 'OggS', 'ADIF', 'APETAGEX'].any(word.startsWith)) return true;
  if (head.length < 12) return false;
  if (word.startsWith('RIFF') || word.startsWith('RF64')) return word.endsWith('WAVE');
  return const ['ftyp', 'moov', 'mdat', 'free', 'skip', 'wide'].contains(word.substring(4, 8));
}

/// "Artist - Title", with or without a leading track number.
({String? artist, String title}) parseFileName(String name) {
  var s = name.contains(' ') ? name : name.replaceAll('_', ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final bare = s.replaceFirst(RegExp(r'^\d{1,3}(\.| -) '), '').trim();
  if (bare.isNotEmpty) s = bare;
  final cut = s.indexOf(RegExp(' [-\u2013\u2014] '));
  if (cut > 0 && s.substring(cut + 3).trim().isNotEmpty) {
    return (artist: s.substring(0, cut).trim(), title: s.substring(cut + 3).trim());
  }
  return (artist: null, title: s.isEmpty ? 'Untitled' : s);
}

/// Bytes in the tag after its 10 byte header, or 0 when [head] is not an ID3v2.2-2.4 header.
int id3Size(List<int> head) {
  if (head.length < 10 || head[0] != 0x49 || head[1] != 0x44 || head[2] != 0x33) return 0;
  if (head[3] < 2 || head[3] > 4) return 0;
  return _syncSafe(head, 6);
}

const _frames = {
  'TT2': 'title', 'TP1': 'artist', 'TAL': 'album', 'TLE': 'length', //
  'TIT2': 'title', 'TPE1': 'artist', 'TALB': 'album', 'TLEN': 'length',
};

/// Reads only the text frames the app shows. Stops quietly at the first malformed frame.
Map<String, String> parseId3(List<int> head, Uint8List body) {
  final version = head[3];
  final flags = head[5];
  // From 2.4 on, unsynchronisation is marked per frame and sizes count the stored bytes.
  if (flags & 0x80 != 0 && version < 4) body = _resync(body);

  var at = 0;
  if (flags & 0x40 != 0) {
    if (version == 2) return const {}; // a compressed tag with no defined format
    if (body.length < 4) return const {};
    at = version == 4 ? _syncSafe(body, 0) : _int(body, 0, 4) + 4;
  }

  final found = <String, String>{};
  final idLength = version == 2 ? 3 : 4;
  final headerLength = version == 2 ? 6 : 10;
  while (at + headerLength <= body.length && body[at] != 0) {
    final id = String.fromCharCodes(body, at, at + idLength);
    final size = switch (version) {
      2 => _int(body, at + 3, 3),
      3 => _int(body, at + 4, 4),
      _ => _syncSafe(body, at + 4),
    };
    final format = version == 2 ? 0 : body[at + 9];
    final start = at + headerLength;
    at = start + size;
    if (size == 0) continue;
    if (at > body.length) break;
    final key = _frames[id];
    if (key == null || found.containsKey(key)) continue;

    var data = Uint8List.sublistView(body, start, at);
    if (version == 3 && format & 0xC0 != 0) continue; // compressed or encrypted
    if (version == 4) {
      if (format & 0x0C != 0) continue;
      final skip = (format & 0x40 != 0 ? 1 : 0) + (format & 0x01 != 0 ? 4 : 0);
      if (skip >= data.length) continue;
      data = Uint8List.sublistView(data, skip);
      if (format & 0x02 != 0) data = _resync(data);
    }
    final text = _text(data);
    if (text.isNotEmpty) found[key] = text;
  }
  return found;
}

String _text(Uint8List data) {
  if (data.length < 2) return '';
  final bytes = Uint8List.sublistView(data, 1, data.length < _maxFrame ? data.length : _maxFrame);
  final text = switch (data[0]) {
    0 => latin1.decode(bytes),
    1 => _utf16(bytes),
    2 => _utf16(bytes, bigEndian: true),
    3 => utf8.decode(bytes, allowMalformed: true),
    _ => '',
  };
  // Several values are separated by NUL; they are shown as one line.
  return cleanText(text
      .split('\u0000')
      .map((s) => cleanText(s.replaceAll('\ufeff', '')).trim())
      .where((s) => s.isNotEmpty)
      .join(', '));
}

String _utf16(Uint8List b, {bool bigEndian = false}) {
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) bigEndian = true;
  return String.fromCharCodes([
    for (var i = 0; i + 1 < b.length; i += 2) bigEndian ? b[i] << 8 | b[i + 1] : b[i + 1] << 8 | b[i],
  ]);
}

/// Undoes unsynchronisation: FF 00 stands for FF.
Uint8List _resync(Uint8List b) {
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < b.length; i++) {
    out.addByte(b[i]);
    if (b[i] == 0xFF && i + 1 < b.length && b[i + 1] == 0) i++;
  }
  return out.takeBytes();
}

int _int(List<int> b, int at, int length) {
  var n = 0;
  for (var i = 0; i < length; i++) {
    n = n << 8 | b[at + i];
  }
  return n;
}

int _syncSafe(List<int> b, int at) =>
    (b[at] & 0x7F) << 21 | (b[at + 1] & 0x7F) << 14 | (b[at + 2] & 0x7F) << 7 | (b[at + 3] & 0x7F);
