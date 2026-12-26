import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../core/models.dart';
import 'codec.dart';
import 'tape_rules.dart';

/// Text code for a whole mixtape: `SLP<version>.<body>`.
///
/// The body is URL-safe base64 without padding of 6 checksum bytes (the start of the SHA-256 of the
/// rest) followed by zlib-compressed JSON. The checksum catches damaged pastes; it is not a signature.
///
/// `file:` tracks only exist on the sender's device, so they are left out of the code.

/// Version 1 also held the length of the tape in minutes, which is ignored now. Apps that know only version 1
/// cannot read a code without it.
const shareCodeVersion = 2;
const maxShareCodeLength = 400000;
const maxSharePayload = 1024 * 1024;
const _checksumLength = 6;

final _format = RegExp(r'^SLP(\d{1,6})\.([A-Za-z0-9_-]+)=*$');

/// Whitespace and the invisible characters chat apps add.
final _noise = RegExp('[\\s\u200b-\u200f\u2060\ufeff]+');

String encodeShareCode(Mixtape m) {
  List<Object?> pack(List<Track> side) => [
        for (final t in side)
          if (!t.isFile) _pack(t),
      ];
  final json = utf8.encode(jsonEncode({
    't': m.title,
    if (m.note.isNotEmpty) 'n': m.note,
    'c': m.labelColor,
    'a': pack(m.sideA),
    'b': pack(m.sideB),
  }));
  final packed = ZLibCodec(level: 9).encode(json);
  final body = base64Url.encode([..._checksum(packed), ...packed]).replaceAll('=', '');
  final code = 'SLP$shareCodeVersion.$body';
  if (json.length > maxSharePayload || code.length > maxShareCodeLength) {
    throw const AppFailure(FailureKind.storage, 'This mixtape has too many songs to share as a code.');
  }
  return code;
}

/// The mixtape inside [code], with the given identity. Throws [AppFailure] with [FailureKind.badLink].
Mixtape decodeShareCode(String code, {required String id, required DateTime createdAt}) {
  // Room for line breaks added in transit, then a hard limit on the code itself.
  if (code.length > maxShareCodeLength * 2) throw _tooBig;
  final clean = code.replaceAll(_noise, '');
  if (clean.length > maxShareCodeLength) throw _tooBig;
  final match = _format.firstMatch(clean);
  if (match == null) {
    throw const AppFailure(FailureKind.badLink, 'That is not a mixtape code. Copy the whole code and paste it again.');
  }
  if (!const [1, shareCodeVersion].contains(int.parse(match[1]!))) {
    throw const AppFailure(FailureKind.badLink,
        'This mixtape code was made by a different version of the app. Update the app and try again.');
  }

  final Uint8List bytes;
  try {
    bytes = base64Url.decode(base64Url.normalize(match[2]!));
  } on FormatException catch (e) {
    throw AppFailure(FailureKind.badLink, _incomplete, e);
  }
  if (bytes.length <= _checksumLength) throw const AppFailure(FailureKind.badLink, _incomplete);
  final packed = Uint8List.sublistView(bytes, _checksumLength);
  final sum = _checksum(packed);
  for (var i = 0; i < _checksumLength; i++) {
    if (sum[i] != bytes[i]) throw const AppFailure(FailureKind.badLink, _incomplete);
  }

  final Mixtape tape;
  try {
    final j = (jsonDecode(utf8.decode(_inflate(packed))) as Map).cast<String, Object?>();
    List<Track> unpack(Object? side) => List.unmodifiable((side! as List).map(_unpack));

    tape = Mixtape(
      id: id,
      createdAt: createdAt,
      title: cleanText(j['t']! as String),
      note: cleanText(j['n'] as String? ?? '', multiline: true),
      labelColor: j['c']! as int,
      sideA: unpack(j['a']),
      sideB: unpack(j['b']),
    );
  } on AppFailure {
    rethrow;
  } catch (e) {
    throw AppFailure(FailureKind.badLink, 'This mixtape code is damaged and cannot be read.', e);
  }
  final problem = whyNotATape(tape);
  if (problem != null) {
    throw AppFailure(FailureKind.badLink, 'This mixtape code breaks the rules for mixtapes, so it cannot be added.', problem);
  }
  return tape;
}

const _incomplete = 'This mixtape code is incomplete or has a typo. Copy the whole code and paste it again.';
const _tooBig = AppFailure(FailureKind.badLink, 'This text is too large to be a mixtape code.');

List<int> _checksum(List<int> bytes) => sha256.convert(bytes).bytes.sublist(0, _checksumLength);

List<Object?> _pack(Track t) {
  final row = [t.id, t.title, t.artist, t.duration.inMilliseconds, t.album, t.artUrl, t.link, t.license];
  while (row.last == null) {
    row.removeLast();
  }
  return row;
}

Track _unpack(Object? row) {
  final r = row! as List;
  Object? at(int i) => i < r.length ? r[i] : null;
  final t = foreignTrack({
    'id': at(0), 'title': at(1), 'artist': at(2), 'ms': at(3), //
    'album': at(4), 'art': at(5), 'link': at(6), 'license': at(7),
  });
  if (t.isFile) throw const FormatException('file tracks cannot be shared');
  if (!t.isKnown) {
    throw const AppFailure(
        FailureKind.badLink, 'This mixtape has songs from a service this app no longer has, so it cannot be added.');
  }
  return t;
}

/// Stops as soon as the output passes [maxSharePayload], so a tiny code cannot fill the memory.
Uint8List _inflate(List<int> packed) {
  final out = BytesBuilder(copy: false);
  final sink = ZLibDecoder().startChunkedConversion(ByteConversionSink.from(_CappedSink(out)));
  sink.add(packed);
  sink.close();
  return out.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.out);
  final BytesBuilder out;

  @override
  void add(List<int> data) {
    if (out.length + data.length > maxSharePayload) throw _tooBig;
    out.add(data);
  }

  @override
  void close() {}
}
