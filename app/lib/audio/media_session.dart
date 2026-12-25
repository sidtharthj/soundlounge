library;

import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import 'device_player.dart';

MediaSessionHandler? _handler;

/// Connects [player] to the Android notification, lock screen and headset buttons, and to
/// Now Playing on macOS. Playback works without it, so a failure here is only logged.
Future<void> attachMediaSession(DevicePlayer player) async {
  if (!Platform.isAndroid && !Platform.isMacOS) return;
  try {
    // audio_service may be initialised only once per process.
    _handler ??= await AudioService.init(
      builder: MediaSessionHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.soundlounge.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationIcon: 'drawable/ic_notification',
        // Android 12+ does not let a background app return to the foreground, which would break
        // carrying on after a call. The handler lets go by itself after a long pause.
        androidStopForegroundOnPause: false,
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
    _handler!.attach(player);
  } catch (e) {
    debugPrint('Media controls are not available: $e');
  }
}

class MediaSessionHandler extends BaseAudioHandler {
  static const _letGoAfter = Duration(minutes: 10);

  DevicePlayer? _player;
  Timer? _letGo;
  bool _released = true;
  Duration _sentPosition = Duration.zero;
  final _sinceSent = Stopwatch();

  void attach(DevicePlayer player) {
    detach();
    _player = player;
    player.state.addListener(_publish);
    player.duration.addListener(_publish);
    player.position.addListener(_onPosition);
    _publish();
  }

  void detach() {
    final player = _player;
    if (player == null) return;
    _player = null;
    _letGo?.cancel();
    _letGo = null;
    player.state.removeListener(_publish);
    player.duration.removeListener(_publish);
    player.position.removeListener(_onPosition);
    _release();
  }

  static bool _isOn(PlayerStatus s) => s == PlayerStatus.playing || s == PlayerStatus.loading;

  void _publish() {
    final player = _player;
    if (player == null) return;
    final s = player.state.value;
    final track = s.current;
    // Spotify shows its own controls, and YouTube may not play in the background, so ours would mislead.
    if (track == null || DevicePlayer.remoteSources.contains(track.source)) return _release();

    final on = _isOn(s.status);
    if (on) {
      _released = false;
      _letGo?.cancel();
      _letGo = null;
    } else {
      // Nothing to show until something has been played, or once the notification was dismissed.
      if (_released) return;
      _letGo ??= Timer(_letGoAfter, () {
        // Also gives up waiting for a call to end.
        unawaited(player.pause());
        _release();
      });
    }

    final item = mediaItemFor(track, player.duration.value);
    final old = mediaItem.value;
    if (old == null || old.id != item.id || old.duration != item.duration || old.title != item.title) {
      mediaItem.add(item);
    }
    _sentPosition = player.position.value;
    _sinceSent
      ..reset()
      ..start();
    playbackState.add(PlaybackState(
      controls: [MediaControl.skipToPrevious, on ? MediaControl.pause : MediaControl.play, MediaControl.skipToNext],
      androidCompactActionIndices: const [0, 1, 2],
      systemActions: const {MediaAction.seek, MediaAction.playPause},
      processingState:
          s.status == PlayerStatus.loading ? AudioProcessingState.buffering : AudioProcessingState.ready,
      // Stays true while the next song loads, so Android keeps the app awake with the screen off.
      playing: on,
      updatePosition: _sentPosition,
    ));
  }

  /// The system counts along by itself; tell it only when the real position differs.
  void _onPosition() {
    final player = _player;
    if (player == null || _released) return;
    final moving = player.state.value.status == PlayerStatus.playing;
    final expected = moving ? _sentPosition + _sinceSent.elapsed : _sentPosition;
    if ((player.position.value - expected).abs() > const Duration(milliseconds: 1500)) _publish();
  }

  void _release() {
    _letGo?.cancel();
    _letGo = null;
    if (_released) return;
    _released = true;
    playbackState.add(PlaybackState());
  }

  @override
  Future<void> play() async => _player?.play();
  @override
  Future<void> pause() async => _player?.pause();
  @override
  Future<void> skipToNext() async => _player?.next();
  @override
  Future<void> skipToPrevious() async => _player?.previous();
  @override
  Future<void> seek(Duration position) async => _player?.seek(position);

  /// The notification was dismissed.
  @override
  Future<void> stop() async {
    await _player?.pause();
    _release();
  }

  /// The app was swiped away: keep playing, but do not linger when paused.
  @override
  Future<void> onTaskRemoved() async {
    final player = _player;
    if (player != null && !_isOn(player.state.value.status)) await stop();
  }
}

@visibleForTesting
MediaItem mediaItemFor(Track t, Duration duration) {
  final art = t.artUrl == null ? null : Uri.tryParse(t.artUrl!);
  return MediaItem(
    id: t.id,
    title: t.title,
    artist: t.artist,
    album: t.album,
    duration: duration > Duration.zero ? duration : null,
    artUri: art != null && (art.isScheme('https') || art.isScheme('file')) ? art : null,
  );
}
