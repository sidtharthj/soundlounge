import 'dart:async';

import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/data/local_library.dart';
import 'package:soundlounge/source/source_base.dart' show PerTrackDownload;

Track track(String id, {int seconds = 180, String? title, String artist = 'Artist', String? link}) =>
    Track(id: id, title: title ?? 'Song $id', artist: artist, duration: Duration(seconds: seconds), link: link);

/// Serves bytes from memory. Each read can be held open through [gates].
class FakeSource implements MusicSource, PerTrackDownload, TrackDownloadRule {
  FakeSource(this.key, {this.canDownload = true});

  @override
  final String key;
  @override
  String get name => key.toUpperCase();
  @override
  bool canDownload;

  final bodies = <String, List<List<int>>>{};
  final lengths = <String, int>{};
  final gates = <String, Completer<void>>{};
  final refused = <String, String>{};
  final failures = <String, Object>{};
  final started = <String>[];
  String mimeType = 'audio/mpeg';
  int open = 0, mostOpen = 0;

  /// Like Audius, knows nothing about a track until it was asked.
  final asked = <String>[];
  @override
  Future<bool> canDownloadTrack(String trackId) async {
    asked.add(trackId);
    await Future<void>.delayed(Duration.zero);
    return !refused.containsKey(trackId);
  }

  @override
  String? whyNotDownload(Track track) => asked.contains(track.id) ? refused[track.id] : 'Not known yet.';

  @override
  Future<AudioStreamRef> resolveAudio(String trackId) async {
    started.add(trackId);
    if (failures[trackId] case final e?) throw e;
    final body = bodies[trackId] ?? [List.filled(100, 1)];
    return AudioStreamRef(
      url: Uri.parse('https://example.test/${Uri.encodeComponent(trackId)}'),
      mimeType: mimeType,
      contentLength: lengths[trackId] ?? body.fold(0, (n, c) => n + c.length),
      bitrate: 128000,
      headers: {'id': trackId},
    );
  }

  /// Sends the first chunk, waits for the gate if there is one, then sends the rest.
  @override
  Stream<List<int>> readAudio(AudioStreamRef ref, {int start = 0, int? end}) async* {
    final id = ref.headers['id']!;
    open++;
    if (open > mostOpen) mostOpen = open;
    try {
      final body = bodies[id] ?? [List.filled(100, 1)];
      for (final (i, chunk) in body.indexed) {
        if (i == 1 || body.length == 1) await gates[id]?.future;
        yield chunk;
      }
    } finally {
      open--;
    }
  }

  @override
  Future<List<Track>> search(String query, {int limit = 25}) => throw UnimplementedError();
  @override
  Future<({String title, List<Track> tracks})> openLink(String link) => throw UnimplementedError();
  @override
  Future<List<Track>> related(Track seed) => throw UnimplementedError();
  @override
  void close() {}
}

class FakeRegistry implements SourceRegistry {
  FakeRegistry(this.all);
  @override
  final List<FakeSource> all;
  @override
  MusicSource of(String trackId) => all.firstWhere((s) => trackId.startsWith('${s.key}:'),
      orElse: () => throw const AppFailure(FailureKind.unavailable, 'This source is not available.'));
  @override
  MusicSource? forLink(String link) => null;
}
