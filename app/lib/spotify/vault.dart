import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/models.dart';
import 'secrets.dart';

/// JSON documents on disk, encrypted with AES-GCM. The key lives in [Secrets], so without it the
/// files are noise. Work runs one piece at a time, off the main isolate.
class Vault {
  Vault(this.dir, this._secrets);
  final Directory dir;
  final Secrets _secrets;
  static const keyName = 'spotify.cacheKey';

  List<int>? _key;
  Future<void> _tail = Future.value();

  Future<T> _inLine<T>(Future<T> Function() work) {
    final done = _tail.then((_) => work());
    _tail = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  /// Hashed, so that a file name says nothing about the playlist in it.
  File _file(String name) => File(p.join(dir.path, '${sha256.convert(utf8.encode(name)).toString().substring(0, 32)}.bin'));

  Future<List<int>?> _loadKey() async {
    if (_key != null) return _key;
    final saved = await _secrets.read(keyName);
    if (saved == null) return null;
    try {
      final key = base64Decode(saved);
      if (key.length == 32) return _key = key;
    } on FormatException {
      // Unusable; treated as lost.
    }
    return null;
  }

  /// Null when there is nothing, or nothing that can be read. It can always be fetched again.
  Future<Map<String, Object?>?> read(String name) => _inLine(() async {
        final file = _file(name);
        try {
          if (!await file.exists()) return null;
          final key = await _loadKey();
          if (key == null) return null;
          return await compute(_open, (key, name, await file.readAsBytes()));
        } on AppFailure {
          rethrow;
        } catch (e) {
          debugPrint('Spotify cache: a document was not readable (${e.runtimeType})');
          return null;
        }
      });

  Future<void> write(String name, Map<String, Object?> doc) => _inLine(() async {
        var key = await _loadKey();
        if (key == null) {
          key = await (await AesGcm.with256bits().newSecretKey()).extractBytes();
          await _secrets.write(keyName, base64Encode(key));
          _key = key;
        }
        final bytes = await compute(_seal, (key, name, doc));
        try {
          await dir.create(recursive: true);
          final file = _file(name), part = File('${file.path}.part');
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(file.path);
        } on FileSystemException catch (e) {
          throw AppFailure(FailureKind.storage, 'Your Spotify lists could not be saved. Check that there is free space.', e);
        }
      });

  /// Deletes every document that is not named.
  Future<void> keepOnly(Iterable<String> names) => _inLine(() async {
        final keep = {for (final n in names) p.basename(_file(n).path)};
        if (!await dir.exists()) return;
        try {
          await for (final f in dir.list()) {
            if (f is File && !keep.contains(p.basename(f.path))) await f.delete();
          }
        } on FileSystemException catch (e) {
          throw AppFailure(FailureKind.storage, 'Old Spotify lists could not be deleted.', e);
        }
      });

  /// The key goes first: after that nothing left on the disk can be read, whatever happens next.
  Future<void> wipe() => _inLine(() async {
        _key = null;
        await _secrets.delete(keyName);
        try {
          if (await dir.exists()) await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          throw AppFailure(FailureKind.storage, 'Some Spotify files could not be deleted. Try again in a moment.', e);
        }
      });
}

Future<Uint8List> _seal((List<int> key, String name, Map<String, Object?> doc) m) async {
  final box = await AesGcm.with256bits()
      .encrypt(utf8.encode(jsonEncode(m.$3)), secretKey: SecretKeyData(m.$1), aad: utf8.encode(m.$2));
  return box.concatenation();
}

Future<Map<String, Object?>> _open((List<int> key, String name, Uint8List bytes) m) async {
  final box = SecretBox.fromConcatenation(m.$3, nonceLength: 12, macLength: 16);
  final clear = await AesGcm.with256bits().decrypt(box, secretKey: SecretKeyData(m.$1), aad: utf8.encode(m.$2));
  return jsonDecode(utf8.decode(clear)) as Map<String, Object?>;
}
