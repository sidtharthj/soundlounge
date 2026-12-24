library;

import 'dart:io';

import '../core/contracts.dart';
import '../core/models.dart';
import 'source_base.dart';
import 'source_http.dart';

/// The user's own files. The library knows the tracks; this only opens them for reading.
class FileSource implements MusicSource {
  FileSource(this._lookup);

  final Track? Function(String id) _lookup;

  static const _types = {
    'mp3': 'audio/mpeg',
    'm4a': 'audio/mp4',
    'aac': 'audio/aac',
    'flac': 'audio/flac',
    'ogg': 'audio/ogg',
    'oga': 'audio/ogg',
    'opus': 'audio/ogg',
    'wav': 'audio/wav',
    'aif': 'audio/aiff',
    'aiff': 'audio/aiff',
    'wma': 'audio/x-ms-wma',
  };

  /// The audio type for a file name, or null when the app does not treat it as audio.
  static String? mimeTypeFor(String path) => _types[path.substring(path.lastIndexOf('.') + 1).toLowerCase()];

  @override
  String get key => 'file';
  @override
  String get name => 'My files';

  /// They are already on the device.
  @override
  bool get canDownload => false;

  @override
  Future<List<Track>> search(String query, {int limit = 25}) async => const [];

  @override
  Future<({String title, List<Track> tracks})> openLink(String link) async =>
      throw badLink('Your own files are added from the library, not from a link.');

  @override
  Future<List<Track>> related(Track seed) async => const [];

  @override
  Future<AudioStreamRef> resolveAudio(String trackId) async {
    nativeIdOf(key, trackId);
    final track = _lookup(trackId);
    final path = track?.link;
    if (track == null || path == null) {
      throw const AppFailure(FailureKind.unavailable, 'This file is no longer in your library.');
    }
    final type = requireAudio(mimeTypeFor(path));
    final int length;
    try {
      length = await File(path).length();
    } on FileSystemException catch (e) {
      throw _missing(e);
    }
    if (length == 0) throw const AppFailure(FailureKind.unavailable, 'This file is empty.');
    final ms = track.duration.inMilliseconds;
    return AudioStreamRef(
      url: Uri.file(path),
      mimeType: type,
      contentLength: length,
      bitrate: ms > 0 ? length * 8000 ~/ ms : 0,
    );
  }

  @override
  Stream<List<int>> readAudio(AudioStreamRef ref, {int start = 0, int? end}) async* {
    if (start < 0) start = 0;
    if (end != null && end <= start) return;
    if (!ref.url.isScheme('file')) throw _missing(ref.url);
    try {
      yield* File.fromUri(ref.url).openRead(start, end).handleError((Object e) => throw _missing(e));
    } on FileSystemException catch (e) {
      throw _missing(e);
    }
  }

  @override
  void close() {}

  static AppFailure _missing(Object cause) => AppFailure(
      FailureKind.unavailable, 'This file could not be opened, so it may have been moved or deleted.', cause);
}
