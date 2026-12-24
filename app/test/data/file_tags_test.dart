import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:soundlounge/data/file_tags.dart';

List<int> size(int n, {bool safe = true}) =>
    safe ? [n >> 21 & 127, n >> 14 & 127, n >> 7 & 127, n & 127] : [n >> 24 & 255, n >> 16 & 255, n >> 8 & 255, n & 255];

List<int> frame(String id, List<int> data, {int version = 3, int format = 0}) => [
      ...ascii.encode(id),
      if (version == 2) ...size(data.length, safe: false).skip(1) else ...size(data.length, safe: version == 4),
      if (version != 2) ...[0, format],
      ...data,
    ];

List<int> tag(List<List<int>> frames, {int version = 3, int flags = 0}) {
  final body = [for (final f in frames) ...f];
  return [0x49, 0x44, 0x33, version, 0, flags, ...size(body.length), ...body];
}

List<int> utf16le(String s) => [0xFF, 0xFE, for (final u in s.codeUnits) ...[u & 255, u >> 8]];
List<int> utf16be(String s) => [for (final u in s.codeUnits) ...[u >> 8, u & 255]];

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tags'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<FileTags> read(List<int> bytes, [String name = 'Some One - Some Thing.mp3']) =>
      readFileTags(File(p.join(dir.path, name))..writeAsBytesSync(bytes));

  test('v2.3 with UTF-16, after a picture frame', () async {
    final t = await read(tag([
      frame('APIC', List.filled(70000, 7)),
      frame('TIT2', [1, ...utf16le('夜 🎵')]),
      frame('TPE1', [0, ...latin1.encode('Björk')]),
      frame('TALB', [0, ...latin1.encode('Post'), 0]),
      frame('TLEN', [0, ...ascii.encode('215000')]),
    ]));
    expect([t.title, t.artist, t.album, t.duration], ['夜 🎵', 'Björk', 'Post', const Duration(seconds: 215)]);
  });

  test('v2.4 with UTF-8, several artists and big-endian UTF-16', () async {
    final t = await read(tag([
      frame('TPE1', [3, ...utf8.encode('Аня\u0000Борис')], version: 4),
      frame('TIT2', [2, ...utf16be('Дом')], version: 4),
    ], version: 4));
    expect([t.title, t.artist, t.duration], ['Дом', 'Аня, Борис', Duration.zero]);
  });

  test('v2.2 and unsynchronised tags', () async {
    final old = await read(tag([frame('TT2', [0, 65], version: 2), frame('TP1', [0, 66], version: 2)], version: 2));
    expect([old.title, old.artist], ['A', 'B']);
    final body = frame('TIT2', [1, ...utf16le('Hi')]);
    final unsynced = [for (final b in body) ...b == 0xFF ? [0xFF, 0] : [b]];
    final t = await read([0x49, 0x44, 0x33, 3, 0, 0x80, ...size(unsynced.length), ...unsynced]);
    expect(t.title, 'Hi');
  });

  test('broken tags fall back to the file name', () async {
    final good = tag([frame('TIT2', [0, 65, 66])]);
    for (final bytes in <List<int>>[
      [],
      [0x49, 0x44],
      good.sublist(0, good.length - 1),
      [0x49, 0x44, 0x33, 3, 0, 0x40, 0, 0, 0, 2, 1, 1],
      [0x49, 0x44, 0x33, 4, 0, 0x40, 0, 0, 0, 5, 127, 127, 127, 127, 1],
      tag([frame('TIT2', [0, 32, 0])]),
      tag([frame('TIT2', [9, 65])]),
      List.filled(500, 0xFF),
    ]) {
      final t = await read(bytes);
      expect([t.title, t.artist], ['Some Thing', 'Some One'], reason: '$bytes');
    }
    expect(parseId3([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0], Uint8List(0)), isEmpty);
  });

  test('file names', () {
    expect(parseFileName('Artist - Title - Live'), (artist: 'Artist', title: 'Title - Live'));
    expect(parseFileName('01 - Artist - Title'), (artist: 'Artist', title: 'Title'));
    expect(parseFileName('03. Title'), (artist: null, title: 'Title'));
    expect(parseFileName('99 Problems'), (artist: null, title: '99 Problems'));
    expect(parseFileName('Some_Artist_-_Some_Title'), (artist: 'Some Artist', title: 'Some Title'));
    expect(parseFileName('椎名林檎 – 丸ノ内'), (artist: '椎名林檎', title: '丸ノ内'));
    expect(parseFileName('well-known'), (artist: null, title: 'well-known'));
  });
}
