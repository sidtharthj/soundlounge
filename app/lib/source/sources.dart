/// Entry point of the source layer.
library;

import 'package:http/http.dart' as http;

import '../core/contracts.dart';
import '../core/models.dart';
import 'archive_source.dart';
import 'audius_source.dart';
import 'file_source.dart';
import 'source_base.dart';
import 'source_http.dart';
import 'youtube_source.dart';

export 'source_base.dart' show canDownloadTrack;

/// [client] is shared when given and stays the caller's to close; otherwise each source has its own.
/// [fileLookup] finds the user's own files by track id.
SourceRegistry createSources({http.Client? client, Track? Function(String id)? fileLookup}) => _Registry([
      AudiusSource(client: client),
      ArchiveSource(client: client),
      YouTubeSource(client: client),
      FileSource(fileLookup ?? (_) => null),
    ]);

class _Registry implements SourceRegistry {
  _Registry(List<MusicSource> sources) : all = List.unmodifiable(sources);

  @override
  final List<MusicSource> all;

  @override
  MusicSource of(String trackId) {
    for (final s in all) {
      if (trackId.startsWith('${s.key}:')) return s;
    }
    throw const AppFailure(FailureKind.unavailable, 'This song comes from a source this app does not have.');
  }

  @override
  MusicSource? forLink(String link) {
    final uri = parseLink(link);
    if (uri == null) return null;
    for (final s in all) {
      if (s is LinkOwner && (s as LinkOwner).ownsLink(uri)) return s;
    }
    return null;
  }
}
