import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/data/share_code.dart';

import 'fakes.dart';

Mixtape tape({List<Track> a = const [], List<Track> b = const [], String note = ''}) => Mixtape(
    id: 'x', title: 'Night drive', createdAt: DateTime(2026), labelColor: 3, note: note, //
    sideA: a, sideB: b);

Mixtape decode(String code) => decodeShareCode(code, id: 'new', createdAt: DateTime(2027));

String seal(Object? json, {int version = 2}) => sealBytes(ZLibEncoder().convert(utf8.encode(jsonEncode(json))), version);
String sealBytes(List<int> packed, [int version = 2]) =>
    'SLP$version.${base64Url.encode([...sha256.convert(packed).bytes.take(6), ...packed]).replaceAll('=', '')}';

Matcher badLink([String? part]) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', FailureKind.badLink)
    .having((f) => f.message, 'message', allOf(endsWith('.'), contains(part ?? ''))));

void main() {
  final row = ['youtube:00000000001', 'T', 'A', 60000];
  Map<String, Object?> payload({Object? a, Object? b, Object? c = 0, Object? t = 'T'}) =>
      {'t': t, 'c': c, 'a': a ?? [row], 'b': b ?? []};

  test('round trip keeps everything, with emoji and other scripts', () {
    final original = Mixtape(
      id: 'x', title: '夜のドライブ 🌃👩‍🚀', note: 'für dich\nمرحبا — नमस्ते', createdAt: DateTime(2026), //
      labelColor: 5,
      sideA: const [
        Track(
            id: 'youtube:abc-DEF_123', title: 'Песня 🎵', artist: 'Björk & 방탄', //
            duration: Duration(milliseconds: 123456), album: 'Äpfel', artUrl: 'https://img.youtube.com/vi/abc-DEF_123/hqdefault.jpg',
            link: 'https://www.youtube.com/watch?v=abc-DEF_123', license: 'CC BY'),
      ],
      sideB: [track('youtube:0000000000b')],
    );
    final code = encodeShareCode(original);
    expect(code, matches(RegExp(r'^SLP2\.[A-Za-z0-9_-]+$')));
    final back = decode(code);
    expect(back.id, 'new');
    expect(back.createdAt, DateTime(2027));
    expect([back.title, back.note, back.labelColor], [original.title, original.note, original.labelColor]);
    expect(back.sideA.single.toJson(), original.sideA.single.toJson());
    expect(back.sideB.single.toJson(), original.sideB.single.toJson());
  });

  test('survives being wrapped, padded and sprinkled with invisible characters', () {
    final code = encodeShareCode(tape(a: [track('youtube:00000000001'), track('youtube:00000000002')]));
    final wrapped = code.replaceAllMapped(RegExp('.{10}'), (m) => '${m[0]}\r\n \u200b\t');
    expect(decode('\ufeff  \n$wrapped\n\n').sideA, hasLength(2));
    expect(decode('$code==').sideA, hasLength(2));
  });

  test('file tracks are left out', () {
    final code = encodeShareCode(tape(a: [track('file:abc', link: r'C:\Users\me\secret.mp3'), track('youtube:00000000001')]));
    expect(decode(code).sideA.map((t) => t.id), ['youtube:00000000001']);
  });

  test('an empty mixtape, long sides and unknown lengths work', () {
    expect(decode(encodeShareCode(tape())).isEmpty, isTrue);
    final long = tape(
      a: [for (var i = 0; i < 2000; i++) track('youtube:${'$i'.padLeft(11, '0')}', seconds: 9000)],
      b: [track('youtube:00000000001', seconds: 0)],
    );
    final back = decode(encodeShareCode(long));
    expect((back.sideA.length, back.length(TapeSide.a)), (2000, const Duration(seconds: 9000 * 2000)));
    expect(back.sideA.last.id, 'youtube:00000001999');
    expect(back.sideB.single.duration, Duration.zero);
  });

  test('a mixtape too long for a code is refused in one sentence', () {
    final huge = tape(a: [for (var i = 0; i < 20000; i++) track('youtube:${'$i'.padLeft(11, '0')}')]);
    expect(
        () => encodeShareCode(huge),
        throwsA(isA<AppFailure>()
            .having((f) => f.kind, 'kind', FailureKind.storage)
            .having((f) => f.message, 'message', 'This mixtape has too many songs to share as a code.')));
  });

  test('codes of earlier versions still work, whatever length they name', () {
    for (final m in [60, 90, 9000, 'x', null]) {
      final back = decode(seal({...payload(b: [['youtube:0000000000b', 'U', 'B', 5000000]]), 'm': m, 'n': 'hi'}, version: 1));
      expect((back.title, back.note, back.sideA.single.title, back.sideB.single.title), ('T', 'hi', 'T', 'U'));
    }
    expect(() => decode(seal({...payload(a: [row, row]), 'm': 60}, version: 1)), badLink('rules'));
  });

  test('typos, missing pieces and other text are refused', () {
    final code = encodeShareCode(tape(a: [track('youtube:00000000001')]));
    final i = code.length ~/ 2;
    expect(() => decode(code.replaceRange(i, i + 1, code[i] == 'A' ? 'B' : 'A')), badLink('typo'));
    for (final part in [code.length - 1, code.length - 2, code.length - 5, 9]) {
      expect(() => decode(code.substring(0, part)), badLink());
    }
    for (final text in ['', 'hello', 'SLP1.', 'SLP2.', 'SLP1.A', 'SLP2.A', 'SLP2.!!!!', 'https://a.test/SLP2.abc', code.substring(5)]) {
      expect(() => decode(text), badLink(), reason: text);
    }
  });

  test('unknown versions are refused', () {
    for (final version in [0, 3, 999999]) {
      expect(() => decode(seal(payload(), version: version)), badLink('different version'));
    }
  });

  test('huge input and decompression bombs are refused', () {
    expect(() => decode('SLP1.${'A' * (maxShareCodeLength + 1)}'), badLink('too large'));
    expect(() => decode(' ' * (maxShareCodeLength * 2 + 1)), badLink('too large'));
    final bomb = sealBytes(ZLibEncoder(level: 9).convert(List.filled(30 * 1024 * 1024, 32)));
    expect(bomb.length, lessThan(maxShareCodeLength));
    expect(() => decode(bomb), badLink('too large'));
  });

  test('content that breaks the rules is refused', () {
    final bad = <String, Object?>{
      'not a map': [1],
      'twice': payload(a: [row, row]),
      'negative': payload(a: [['youtube:00000000001', 'T', 'A', -5]]),
      'overflow': payload(a: [['youtube:00000000001', 'T', 'A', 9223372036854775807]]),
      'label': payload(c: -1),
      'no title': payload(t: null),
      'long title': payload(t: 'x' * 500),
      'file track': payload(a: [['file:1', 'T', 'A', 1000, null, null, r'\\evil\x.mp3']]),
      'a service that is gone': payload(a: [['audius:1', 'T', 'A', 1000]]),
      'no source': payload(a: [['nothing', 'T', 'A', 1000]]),
      'wrong types': payload(a: [[1, 2, 3, 4]]),
      'missing side': {'t': 'T', 'c': 0, 'a': []},
    };
    bad.forEach((name, json) => expect(() => decode(seal(json)), badLink(), reason: name));
    expect(() => decode(sealBytes([1, 2, 3])), badLink());
    // The same song on both sides is allowed.
    expect(decode(seal(payload(a: [row], b: [row]))).sideB, hasLength(1));
  });

  test('addresses in a code are never used, whatever they are', () {
    const id = 'abcdefghijk';
    for (final url in ['https://evil.test/x', 'http://192.168.1.1/reboot', 'file:///c:/x.png', 'javascript:alert(1)', '', 'https://www.youtube.com/redirect?q=evil.test']) {
      final t = decode(seal(payload(a: [['youtube:$id', 'T', 'A', 1000, null, url, url]]))).sideA.single;
      expect((t.artUrl, t.link), ('https://img.youtube.com/vi/$id/hqdefault.jpg', 'https://www.youtube.com/watch?v=$id'));
    }
    for (final bad in ['short', 'abcdefghij"', 'abcdefghijk\n', '../../../../', 'abcdefghijkl', '']) {
      expect(() => decode(seal(payload(a: [['youtube:$bad', 'T', 'A', 1000]]))), badLink('damaged'), reason: bad);
    }
  });

  test('numbers that are none, and very deep nesting, are refused', () {
    String raw(String json) => sealBytes(ZLibEncoder().convert(utf8.encode(json)));
    for (final ms in ['1e999', '-1e999', '"5"', 'null']) {
      expect(() => decode(raw('{"t":"T","c":0,"a":[["youtube:abcdefghijk","T","A",$ms]],"b":[]}')), badLink(), reason: ms);
    }
    expect(() => decode(raw('{"t":${'[' * 300000}${']' * 300000}}')), badLink());
  });

  test('unsafe text is cleaned', () {
    final code = seal(payload(a: [
      ['youtube:00000000001', 'a\u0000b\ud800', 'x\u202egnp.\u2066exe\u0085y\u2028z', 1000],
    ]));
    final t = decode(code).sideA.single;
    expect([t.title, t.artist, t.artUrl, t.link], ['a b\ufffd', 'xgnp.exe y z', null, null]);
  });
}
