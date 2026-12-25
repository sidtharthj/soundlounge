import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/contracts.dart';
import '../core/models.dart';
import '../source/source_base.dart' show PerTrackDownload;
import 'codec.dart';
import 'json_store.dart';

/// Optional for a [MusicSource] whose tracks differ: implement it next to MusicSource to refuse
/// single tracks. [MusicSource.canDownload] is always checked first, and a source that is also
/// [PerTrackDownload] is asked about the track before this, so the answer here is up to date.
abstract interface class TrackDownloadRule {
  /// One plain sentence saying why [track] may not be saved, or null when it may.
  String? whyNotDownload(Track track);
}

class _Record {
  _Record(this.track, this.status, {this.file, this.bytes = 0, this.error, this.doneAt = 0});

  factory _Record.fromJson(Map<String, Object?> j) {
    final status = DownloadStatus.values.byName(j['status']! as String);
    final file = j['file'] as String?;
    if (status == DownloadStatus.none || status == DownloadStatus.done && !_ownFile.hasMatch(file ?? '')) {
      throw const FormatException('bad download');
    }
    return _Record(storedTrack(j['track']), status == DownloadStatus.running ? DownloadStatus.queued : status,
        file: file, bytes: j['bytes'] as int? ?? 0, error: j['error'] as String?, doneAt: j['at'] as int? ?? 0);
  }

  final Track track;
  DownloadStatus status;
  String? file;
  int bytes;
  double progress = 0;
  String? error;
  int doneAt;

  /// The source was asked in this session, so [DownloadQueue._run] need not ask again.
  bool allowed = false;

  Map<String, Object?> toJson() => {
        'track': track.toJson(),
        'status': (status == DownloadStatus.running ? DownloadStatus.queued : status).name,
        if (file != null) 'file': file,
        if (bytes > 0) 'bytes': bytes,
        if (error != null) 'error': error,
        if (doneAt > 0) 'at': doneAt,
      };
}

class _Job {
  bool cancelled = false;
  final _stop = Completer<Never>();
  StreamIterator<List<int>>? chunks;
  late final Future<void> done;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _stop.future.ignore();
    _stop.completeError(const _Cancelled());
    chunks?.cancel().ignore(); // also ends a pending read
  }

  void check() {
    if (cancelled) throw const _Cancelled();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// Every name this class creates, so cleaning up can never touch anything else.
final _ownFile = RegExp(r'^[0-9a-f]{40}\.(mp3|m4a|aac|flac|ogg|opus|wav|webm|audio)$');
final _ownPart = RegExp(r'^[0-9a-f]{40}\.part$');

/// Saves tracks to [dir], [parallel] at a time, in the order they were asked for.
/// Failed downloads stay failed until the user starts them again.
class DownloadQueue {
  DownloadQueue({
    required this.dir,
    required this.sources,
    required this.save,
    required this.changed,
    required this.progressed,
    this.stallTimeout = const Duration(seconds: 30),
  });

  static const parallel = 2;

  final Directory dir;
  final SourceRegistry sources;

  /// Stores [toJson].
  final Future<void> Function() save;
  final void Function() changed;
  final void Function() progressed;
  final Duration stallTimeout;

  final _records = <String, _Record>{};
  final _jobs = <String, _Job>{};
  bool _closed = false;

  List<Object?> toJson() => [for (final r in _records.values) r.toJson()];

  /// Restores the list. Returns false when an entry had to be skipped. Leftover files are only
  /// cleaned up when the list is known to be current ([clean]).
  Future<bool> restore(List<Object?> items, {required bool clean}) async {
    var complete = true;
    for (final item in items) {
      try {
        final r = _Record.fromJson((item as Map).cast());
        if (r.status == DownloadStatus.done && !_isComplete(r)) {
          r
            ..status = DownloadStatus.failed
            ..error = 'The saved file is missing or damaged. Download it again.';
        }
        _records[r.track.id] = r;
      } catch (_) {
        complete = false;
      }
    }
    await dir.create(recursive: true);
    final known = {
      for (final r in _records.values)
        if (r.status == DownloadStatus.done) r.file,
    };
    await for (final f in dir.list(followLinks: false)) {
      final name = p.basename(f.path);
      if (f is! File) continue;
      if (_ownPart.hasMatch(name) || clean && complete && _ownFile.hasMatch(name) && !known.contains(name)) {
        await _delete(f);
      }
    }
    return complete;
  }

  bool _isComplete(_Record r) {
    final stat = FileStat.statSync(p.join(dir.path, r.file));
    return stat.type == FileSystemEntityType.file && stat.size == r.bytes;
  }

  List<Track> get downloaded {
    final done = _records.values.where((r) => r.status == DownloadStatus.done).toList()
      ..sort((a, b) => b.doneAt.compareTo(a.doneAt));
    return List.unmodifiable(done.map((r) => r.track));
  }

  int get bytes => _records.values.fold(0, (n, r) => r.status == DownloadStatus.done ? n + r.bytes : n);

  DownloadState state(String id) {
    final r = _records[id];
    return switch (r?.status) {
      null => const DownloadState(DownloadStatus.none),
      DownloadStatus.done => const DownloadState(DownloadStatus.done, 1),
      final s => DownloadState(s, r!.progress, r.error),
    };
  }

  String? path(String id) {
    final r = _records[id];
    if (r == null || r.status != DownloadStatus.done) return null;
    final path = p.join(dir.path, r.file);
    return File(path).existsSync() ? path : null;
  }

  Future<void> start(Track t) async {
    bool present() => switch (_records[t.id]?.status) {
          DownloadStatus.queued || DownloadStatus.running => true,
          DownloadStatus.done => path(t.id) != null,
          _ => false,
        };
    if (present()) return;
    try {
      await _allowed(t);
    } on AppFailure {
      rethrow;
    } catch (e) {
      throw AppFailure(FailureKind.unknown, _sentence(e), e);
    }
    if (_closed || present()) return; // tapped twice while the source was asked
    _records
      ..remove(t.id) // a new attempt goes to the end of the queue
      ..[t.id] = (_Record(t, DownloadStatus.queued)..allowed = true);
    changed();
    pump();
    await save();
  }

  Future<void> remove(String id) async {
    final r = _records.remove(id);
    if (r == null) return;
    changed();
    final job = _jobs[id];
    if (job != null) {
      job.cancel();
      await job.done;
    } else if (r.file != null) {
      // If the file is in use it cannot be deleted now; the next start cleans it up.
      await _delete(File(p.join(dir.path, r.file)));
    }
    await save();
  }

  /// Stops running downloads and leaves them queued for the next start.
  Future<void> close() async {
    _closed = true;
    final jobs = _jobs.values.toList();
    for (final j in jobs) {
      j.cancel();
    }
    await Future.wait(jobs.map((j) => j.done));
  }

  void pump() {
    if (_closed) return;
    for (final r in _records.values.toList()) {
      if (_jobs.length >= parallel) return;
      // A cancelled job for the same track must finish cleaning up first.
      if (r.status != DownloadStatus.queued || _jobs.containsKey(r.track.id)) continue;
      final job = _Job();
      _jobs[r.track.id] = job;
      r.status = DownloadStatus.running;
      job.done = _run(r, job);
    }
  }

  /// The source of [t] if it lets the user keep a copy. May need one request.
  Future<void> _allowed(Track t) async {
    final source = _source(t);
    if (!source.canDownload) {
      throw AppFailure(FailureKind.unavailable, 'Songs from ${source.name} can be played but not saved.');
    }
    final may = source is! PerTrackDownload ||
        await (source as PerTrackDownload).canDownloadTrack(t.id).timeout(stallTimeout);
    final reason = source is TrackDownloadRule ? (source as TrackDownloadRule).whyNotDownload(t) : null;
    if (!may || reason != null) {
      throw AppFailure(FailureKind.unavailable, reason ?? 'This song can be played but not saved.');
    }
  }

  MusicSource _source(Track t) {
    if (t.source == 'file') throw const AppFailure(FailureKind.unavailable, 'This song is already on this device.');
    try {
      return sources.of(t.id);
    } on AppFailure {
      rethrow;
    } catch (e) {
      throw AppFailure(FailureKind.unavailable, 'The source of this song is not available.', e);
    }
  }

  static String _sentence(Object e) => switch (e) {
        AppFailure(:final message) => message,
        FileSystemException() => 'The song could not be saved. Check that this device has free space.',
        TimeoutException() => 'The connection stopped responding. Try again.',
        _ => 'The download failed. Try again.',
      };

  Future<void> _run(_Record r, _Job job) async {
    await Future<void>.value(); // lets pump() finish setting up the job
    final base = p.join(dir.path, sha1.convert(utf8.encode(r.track.id)).toString());
    final part = File('$base.part');
    RandomAccessFile? out;
    try {
      changed();
      job.check();
      // The answer may have changed since the last start.
      if (!r.allowed) await Future.any([_allowed(r.track), job._stop.future]);
      job.check();
      final source = _source(r.track);
      final ref = await Future.any([source.resolveAudio(r.track.id).timeout(stallTimeout), job._stop.future]);
      job.check();
      await dir.create(recursive: true);
      out = await part.open(mode: FileMode.write);
      job.check();

      // Some servers do not announce a length (0); then the end of the stream has to be trusted.
      final expected = ref.contentLength;
      var got = 0;
      final chunks = job.chunks = StreamIterator(source.readAudio(ref));
      while (await chunks.moveNext().timeout(stallTimeout)) {
        got += chunks.current.length;
        if (expected > 0 && got > expected) break;
        await out.writeFrom(chunks.current);
        job.check();
        if (expected > 0) {
          r.progress = got / expected;
          progressed();
        }
      }
      job.check();
      if (got == 0 || expected > 0 && got != expected) {
        throw const AppFailure(FailureKind.offline, 'The download did not arrive complete. Try again.');
      }
      await out.flush();
      await out.close();
      out = null;
      final file = File('$base.${_extension(ref.mimeType)}');
      await renameFile(part, file.path);
      // Closing cancels too, but then the finished file is worth keeping.
      if (!identical(_records[r.track.id], r)) {
        await _delete(file);
        return;
      }
      final newest = _records.values.fold(0, (n, x) => x.doneAt > n ? x.doneAt : n);
      final now = DateTime.now().microsecondsSinceEpoch;
      r
        ..status = DownloadStatus.done
        ..file = p.basename(file.path)
        ..bytes = got
        ..progress = 1
        ..doneAt = now > newest ? now : newest + 1;
    } catch (e) {
      if (job.cancelled) {
        if (_closed) r.status = DownloadStatus.queued;
      } else {
        r
          ..status = DownloadStatus.failed
          ..progress = 0
          ..error = _sentence(e);
      }
    } finally {
      job.chunks?.cancel().ignore();
      try {
        await out?.close();
      } on FileSystemException {
        // The file is deleted next.
      }
      await _delete(part);
      // Removed just as it finished. A new download of the same song waits for this job to end.
      if (r.file != null && !identical(_records[r.track.id], r)) await _delete(File(p.join(dir.path, r.file)));
      _jobs.remove(r.track.id);
    }
    // Also while closing: a finished file missing from the list would be deleted at the next start.
    save().ignore(); // a failed save is kept and tried again by flush()
    if (_closed) return;
    changed();
    pump();
  }

  static Future<void> _delete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Left for the next start.
    }
  }

  static String _extension(String mimeType) => switch (mimeType.toLowerCase().split(';').first.trim()) {
        'audio/mpeg' || 'audio/mp3' => 'mp3',
        'audio/mp4' || 'audio/m4a' || 'audio/x-m4a' => 'm4a',
        'audio/aac' || 'audio/aacp' => 'aac',
        'audio/flac' || 'audio/x-flac' => 'flac',
        'audio/ogg' || 'audio/vorbis' => 'ogg',
        'audio/opus' => 'opus',
        'audio/wav' || 'audio/x-wav' || 'audio/wave' => 'wav',
        'audio/webm' => 'webm',
        _ => 'audio',
      };
}
