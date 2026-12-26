/// Keeps the sign-in for the sync on this device. All it opens is the app's own folder at Google.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../data/json_store.dart';

/// On Windows the file is locked to the user's Windows account, so a copy of it is of no use anywhere else. On Android
/// and macOS it is in the app's own storage, which the system keeps other apps out of.
class PassStore {
  PassStore(Directory dir) : _file = File(p.join(dir.path, 'pass'));
  final File _file;

  /// Null when there is none, or none that this device can use. Throws an [AppFailure] when it cannot be read just now.
  Future<String?> read() async {
    if (!await _file.exists()) return null;
    final bytes = await readFile(_file);
    try {
      return utf8.decode(Platform.isWindows ? _windows(bytes, lock: false) : bytes);
    } on Exception {
      return null; // from another computer, or damaged: the user signs in again
    }
  }

  Future<void> write(String pass) async {
    final bytes = utf8.encode(pass);
    await _file.parent.create(recursive: true);
    final next = File('${_file.path}.tmp');
    await next.writeAsBytes(Platform.isWindows ? _windows(bytes, lock: true) : bytes, flush: true);
    await next.rename(_file.path);
  }

  Future<void> forget() async {
    for (final f in [_file, File('${_file.path}.tmp')]) {
      // Virus scanners can hold a file for a moment.
      for (var attempt = 0; await f.exists(); attempt++) {
        try {
          await f.delete();
        } on FileSystemException {
          if (attempt == 5) rethrow;
          await Future<void>.delayed(Duration(milliseconds: 10 << attempt));
        }
      }
    }
  }
}

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

typedef _Crypt = Int32 Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _CryptDart = int Function(
    Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

/// Windows' own way of locking something to one account (DPAPI).
Uint8List _windows(List<int> bytes, {required bool lock}) {
  const quiet = 1; // never asks the user anything
  final kernel = DynamicLibrary.open('kernel32.dll');
  final alloc = kernel.lookupFunction<Pointer<Uint8> Function(Uint32, IntPtr), Pointer<Uint8> Function(int, int)>('LocalAlloc');
  final free = kernel.lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('LocalFree');
  final act = DynamicLibrary.open('crypt32.dll').lookupFunction<_Crypt, _CryptDart>(lock ? 'CryptProtectData' : 'CryptUnprotectData');
  const zeroed = 0x40;
  final data = alloc(zeroed, bytes.isEmpty ? 1 : bytes.length), blobs = alloc(zeroed, 2 * sizeOf<_Blob>()).cast<_Blob>();
  if (data == nullptr || blobs == nullptr) throw const FileSystemException('no memory');
  final from = blobs, to = blobs + 1;
  try {
    data.asTypedList(bytes.length).setAll(0, bytes);
    from.ref
      ..size = bytes.length
      ..data = data;
    if (act(from, nullptr, nullptr, nullptr, nullptr, quiet, to) == 0) throw const FileSystemException('locked by another account');
    final out = Uint8List.fromList(to.ref.data.asTypedList(to.ref.size));
    to.ref.data.asTypedList(to.ref.size).fillRange(0, to.ref.size, 0);
    free(to.ref.data.cast());
    return out;
  } finally {
    data.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
    free(data.cast());
    free(blobs.cast());
  }
}
