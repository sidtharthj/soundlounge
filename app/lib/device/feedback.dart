/// The feel of the wheel: a buzz on phones and an optional click.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

abstract interface class WheelFeedback {
  /// One detent. Called often, must return at once.
  void tick();
  void press();
  void dispose();
}

class NoFeedback implements WheelFeedback {
  const NoFeedback();
  @override
  void tick() {}
  @override
  void press() {}
  @override
  void dispose() {}
}

/// Reads its two settings through callbacks so changes apply at once.
class DeviceFeedback implements WheelFeedback {
  DeviceFeedback({required this.clickOn, required this.hapticsOn});
  final bool Function() clickOn, hapticsOn;
  final Stopwatch _since = Stopwatch()..start();
  int _last = -1000;
  _Click? _click;
  bool _loading = false;

  @override
  void tick() {
    if (hapticsOn()) HapticFeedback.selectionClick();
    _sound();
  }

  @override
  void press() {
    if (hapticsOn()) HapticFeedback.lightImpact();
    _sound();
  }

  void _sound() {
    if (!clickOn()) return;
    final now = _since.elapsedMilliseconds;
    if (now - _last < 28) return;
    _last = now;
    final click = _click;
    if (click != null) return click.play();
    if (_loading) return;
    _loading = true;
    _Click.load().then((c) => _click = c, onError: (Object e) {
      debugPrint('Click sound is unavailable: $e');
    });
  }

  @override
  void dispose() => _click?.dispose();
}

abstract interface class _Click {
  void play();
  void dispose();

  static Future<_Click> load() async {
    if (Platform.isWindows) {
      final data = await rootBundle.load('assets/click.wav');
      return _WindowsClick(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    }
    return _PlayerClick.load();
  }
}

/// Windows plays the wav straight from memory, which starts faster than a media player.
class _WindowsClick implements _Click {
  _WindowsClick(Uint8List wav) {
    final alloc = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<Pointer<Uint8> Function(Uint32, IntPtr), Pointer<Uint8> Function(int, int)>('LocalAlloc');
    _wav = alloc(0, wav.length);
    if (_wav == nullptr) throw StateError('no memory for the click sound');
    _wav.asTypedList(wav.length).setAll(0, wav);
  }

  // Lives as long as the app: Windows may still be reading it when a click is cut short.
  late final Pointer<Uint8> _wav;
  final int Function(Pointer<Uint8>, Pointer<Void>, int) _play = DynamicLibrary.open('winmm.dll')
      .lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Void>, Uint32), int Function(Pointer<Uint8>, Pointer<Void>, int)>(
          'PlaySoundW');

  static const _async = 0x1, _noDefault = 0x2, _memory = 0x4;

  @override
  void play() => _play(_wav, nullptr, _async | _noDefault | _memory);
  @override
  void dispose() => _play(nullptr, nullptr, 0);
}

class _PlayerClick implements _Click {
  _PlayerClick(this._players);
  final List<AudioPlayer> _players;
  int _next = 0;

  static Future<_PlayerClick> load() async {
    final players = [
      for (var i = 0; i < 3; i++)
        AudioPlayer(handleInterruptions: false, androidApplyAudioAttributes: false, handleAudioSessionActivation: false),
    ];
    for (final p in players) {
      await p.setAsset('assets/click.wav');
    }
    return _PlayerClick(players);
  }

  @override
  void play() {
    final p = _players[_next];
    _next = (_next + 1) % _players.length;
    p.seek(Duration.zero).then((_) => p.play()).ignore();
  }

  @override
  void dispose() {
    for (final p in _players) {
      p.dispose().ignore();
    }
  }
}
