library;

import '../core/contracts.dart';
import '../core/models.dart';

/// Lets the registry pick a source for a pasted link without a request.
abstract interface class LinkOwner {
  bool ownsLink(Uri uri);
}

/// For sources where the permission to keep a copy differs per track.
abstract interface class PerTrackDownload {
  Future<bool> canDownloadTrack(String trackId);
}

/// Whether a copy of this one track may be kept. Ask this before starting any download.
///
/// [MusicSource.canDownload] covers a whole source: false means never, true means the source
/// allows it in general. On Audius each artist decides per track, so [PerTrackDownload] sources
/// are also asked about the track. That may need one request, and throws [AppFailure] like
/// every other source call.
Future<bool> canDownloadTrack(MusicSource source, String trackId) async {
  if (!source.canDownload) return false;
  return source is! PerTrackDownload || await (source as PerTrackDownload).canDownloadTrack(trackId);
}

/// The part after `<key>:`, or a failure when the id belongs elsewhere or is empty.
String nativeIdOf(String key, String trackId) {
  if (trackId.startsWith('$key:') && trackId.length > key.length + 1) return trackId.substring(key.length + 1);
  throw const AppFailure(FailureKind.unavailable, 'This song could not be found.');
}

AppFailure badLink(String message) => AppFailure(FailureKind.badLink, message);
