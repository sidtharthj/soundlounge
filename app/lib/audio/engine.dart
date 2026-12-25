/// The small surface [DevicePlayer] needs from a playback engine and from the
/// operating system's sound focus. Tests replace both with fakes.
library;

import '../core/models.dart';

/// What the engine is asked to play. Always audio.
sealed class EngineSource {
  const EngineSource();
}

/// A file on this device.
class FileSource extends EngineSource {
  const FileSource(this.path);
  final String path;
}

/// A plain link the engine can fetch and seek in by itself.
class UrlSource extends EngineSource {
  const UrlSource(this.ref);
  final AudioStreamRef ref;
}

/// Bytes read through the music source, for links the engine should not fetch directly.
class ByteSource extends EngineSource {
  ByteSource(this.ref, this._read);
  final AudioStreamRef ref;
  final Stream<List<int>> Function(int start, int? end) _read;

  /// The last read error. Engines replace it with their own vague one, so it is kept here.
  Object? failure;

  /// Engines ask again by themselves after an error. Once the service has said no, it is not asked
  /// again.
  Stream<List<int>> read(int start, int? end) {
    if (failure case final AppFailure f when f.kind.isRefusal) return Stream.error(f);
    return _read(start, end).handleError((Object e, StackTrace s) {
      failure = e;
      Error.throwWithStackTrace(e, s);
    });
  }
}

/// A song another player plays by itself: YouTube's own player or Spotify. Those report their own
/// trouble through [AudioEngine.errors], and handle sound focus themselves.
///
/// That player has its own buttons. Once such a song is loaded, its engine sends
/// - [EnginePhase.idle] when it was paused over there, or something else was started there. A song
///   that ran to its end is [EnginePhase.completed] only, never idle first.
/// - [EnginePhase.ready] while paused when it was resumed over there.
/// Neither may be a late answer to the app's own load, play or pause: the player would take it for the
/// user's wish and turn itself around.
class RemoteSource extends EngineSource {
  const RemoteSource(this.track);
  final Track track;
}

enum EnginePhase { idle, buffering, ready, completed }

abstract interface class AudioEngine {
  Stream<EnginePhase> get phases;
  Stream<Duration> get durations;

  /// Errors after a load has finished. Load errors are thrown by [load].
  Stream<Object> get errors;
  Duration get position;

  /// Prepares [source] without starting it. A newer call cancels an older one, which then throws.
  Future<Duration?> load(EngineSource source, {Duration at = Duration.zero});

  /// Returns once playback has been asked for, not when the track ends.
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Future<void> setVolume(double v);
  Future<void> dispose();
}

enum FocusEvent {
  /// Another sound plays briefly; be quieter until [duckEnd].
  duckBegin,
  duckEnd,

  /// A call or similar; pause and carry on after [pauseEnd].
  pauseBegin,
  pauseEnd,

  /// Another app took over, or headphones were unplugged; pause and stay paused.
  lost,
}

abstract interface class SoundFocus {
  Stream<FocusEvent> get events;

  /// False when the system refuses, for example during a call.
  Future<bool> activate();

  /// Lets others have the sound. [events] go on, and [activate] may be called again.
  Future<void> release();
  Future<void> dispose();
}

/// For platforms without sound focus (Windows).
class NoFocus implements SoundFocus {
  const NoFocus();
  @override
  Stream<FocusEvent> get events => const Stream.empty();
  @override
  Future<bool> activate() async => true;
  @override
  Future<void> release() async {}
  @override
  Future<void> dispose() async {}
}
