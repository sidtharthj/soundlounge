/// The feel of the device: a buzz on phones, an optional click, and the sounds of the cassette deck.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

/// Made by assets/make_tape.py.
enum TapeSound {
  load,
  turn,
  rewind,
  stop;

  String get asset => 'assets/tape_$name.wav';
}

abstract interface class WheelFeedback {
  /// One detent. Called often, must return at once.
  void tick();
  void press();

  /// Takes the place of the one before. [volume] is that of the music.
  void tape(TapeSound sound, double volume);
  void dispose();
}

class NoFeedback implements WheelFeedback {
  const NoFeedback();
  @override
  void tick() {}
  @override
  void press() {}
  @override
  void tape(TapeSound sound, double volume) {}
  @override
  void dispose() {}
}

/// Reads its settings through callbacks so changes apply at once.
class DeviceFeedback implements WheelFeedback {
  DeviceFeedback({required this.clickOn, required this.hapticsOn, required this.tapeOn});
  final bool Function() clickOn, hapticsOn, tapeOn;
  final Stopwatch _since = Stopwatch()..start();
  int _last = -1000;
  _Sound? _click;
  bool _loading = false;

  /// Windows plays one sound at a time, and a click must not cut the tape's short.
  int _tapeUntil = 0;
  final Map<TapeSound, Future<_Sound>> _tapes = {};
  _Sound? _onAir;
  int _asked = 0;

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
    if (now - _last < 28 || now < _tapeUntil) return;
    _last = now;
    final click = _click;
    if (click != null) return click.play(1);
    if (_loading) return;
    _loading = true;
    _Sound.load('assets/click.wav', 3).then((c) => _click = c, onError: (Object e) {
      debugPrint('Click sound is unavailable: $e');
    });
  }

  @override
  Future<void> tape(TapeSound sound, double volume) async {
    final asked = ++_asked;
    if (!tapeOn() || volume <= 0) return _onAir?.stop();
    _tapeUntil = _since.elapsedMilliseconds + (sound == TapeSound.stop ? 200 : 1600);
    try {
      final next = await (_tapes[sound] ??= _Sound.load(sound.asset, 1));
      if (asked != _asked) return;
      _onAir?.stop();
      (_onAir = next).play(volume);
    } catch (e) {
      debugPrint('The tape sound is unavailable: $e');
    }
  }

  @override
  void dispose() {
    _asked++;
    _click?.dispose();
    for (final s in _tapes.values) {
      s.then((s) => s.dispose()).ignore();
    }
  }
}

abstract interface class _Sound {
  void play(double volume);
  void stop();
  void dispose();

  /// [voices]: how many may be heard at once, where the system can do that.
  static Future<_Sound> load(String asset, int voices) async {
    if (Platform.isWindows) {
      final data = await rootBundle.load(asset);
      return _WindowsSound(Uint8List.fromList(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes)));
    }
    return _PlayerSound.load(asset, voices);
  }
}

/// Windows plays the wav straight from memory, which starts faster than a media player.
class _WindowsSound implements _Sound {
  _WindowsSound(this._bytes) {
    final alloc = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<Pointer<Uint8> Function(Uint32, IntPtr), Pointer<Uint8> Function(int, int)>('LocalAlloc');
    _wav = alloc(0, _bytes.length);
    if (_wav == nullptr) throw StateError('no memory for the sound');
    _wav.asTypedList(_bytes.length).setAll(0, _bytes);
  }

  final Uint8List _bytes;

  // Lives as long as the app: Windows may still be reading it when a sound is cut short.
  late final Pointer<Uint8> _wav;
  double _volume = 1;
  final int Function(Pointer<Uint8>, Pointer<Void>, int) _play = DynamicLibrary.open('winmm.dll')
      .lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Void>, Uint32), int Function(Pointer<Uint8>, Pointer<Void>, int)>(
          'PlaySoundW');

  static const _async = 0x1, _noDefault = 0x2, _memory = 0x4, _header = 44;

  @override
  void play(double volume) {
    if (volume != _volume) {
      // Windows has no volume for a single sound, so the samples themselves are made softer.
      stop();
      _volume = volume;
      final from = ByteData.sublistView(_bytes), to = ByteData.sublistView(_wav.asTypedList(_bytes.length));
      for (var i = _header; i + 1 < _bytes.length; i += 2) {
        to.setInt16(i, (from.getInt16(i, Endian.little) * volume).round(), Endian.little);
      }
    }
    _play(_wav, nullptr, _async | _noDefault | _memory);
  }

  @override
  void stop() => _play(nullptr, nullptr, 0);
  @override
  void dispose() => stop();
}

class _PlayerSound implements _Sound {
  _PlayerSound(this._players);
  final List<AudioPlayer> _players;
  int _next = 0;

  static Future<_PlayerSound> load(String asset, int voices) async {
    final players = [
      for (var i = 0; i < voices; i++)
        AudioPlayer(handleInterruptions: false, androidApplyAudioAttributes: false, handleAudioSessionActivation: false),
    ];
    for (final p in players) {
      await p.setAsset(asset);
    }
    return _PlayerSound(players);
  }

  @override
  void play(double volume) {
    final p = _players[_next];
    _next = (_next + 1) % _players.length;
    p.setVolume(volume).ignore();
    p.seek(Duration.zero).then((_) => p.play()).ignore();
  }

  @override
  void stop() {
    for (final p in _players) {
      p.pause().ignore();
    }
  }

  @override
  void dispose() {
    for (final p in _players) {
      p.dispose().ignore();
    }
  }
}
