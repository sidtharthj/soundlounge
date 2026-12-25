/// The feel of the device: a buzz on phones, and the sounds of its wheel, knobs, keys and cassette deck.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'windows_voices.dart';

/// Made by assets/make_presses.py, three takes of each.
enum PressSound {
  wheel(SoundPart.wheel),
  press(SoundPart.press),
  back(SoundPart.press),
  volume(SoundPart.volume),
  scroll(SoundPart.scroll),
  key(SoundPart.key),
  release(SoundPart.key);

  const PressSound(this.part);
  final SoundPart part;
}

/// What has a level of its own in Settings. [normal] is the level at first, out of [levels].
enum SoundPart {
  wheel('Wheel', 6),
  press('Button presses', 6),
  volume('Volume knob', 6, stereo: true),
  scroll('Scroll knob', 6, stereo: true),
  key('Stereo keys', 6, stereo: true),
  tape('Tape deck', levels);

  const SoundPart(this.label, this.normal, {this.stereo = false});
  final String label;
  final int normal;

  /// Only the stereo has it.
  final bool stereo;
  static const levels = 10;
  String get setting => 'level_$name';
}

/// Made by assets/make_tape.py.
enum TapeSound {
  load,
  turn,
  rewind,
  stop;

  String get asset => 'assets/tape_$name.wav';
}

abstract interface class WheelFeedback {
  /// One detent of the wheel or of a knob. Called often, must return at once.
  void tick({bool volume = false});
  void press({bool back = false});

  /// A key of the stereo going down and coming up. What it does may call [press] as well, which is then not heard.
  void keyDown();
  void keyUp();

  /// Takes the place of the one before. [volume] is that of the music.
  void tape(TapeSound sound, double volume);

  /// While a level is being set the wheel itself is silent, so that only [sample] is heard.
  SoundPart? setting;

  /// The sound of [setting] at [level], whether sounds are on or not.
  void sample(int level);
  void dispose();
}

class NoFeedback implements WheelFeedback {
  @override
  SoundPart? setting;
  @override
  void sample(int level) {}
  @override
  void tick({bool volume = false}) {}
  @override
  void press({bool back = false}) {}
  @override
  void keyDown() {}
  @override
  void keyUp() {}
  @override
  void tape(TapeSound sound, double volume) {}
  @override
  void dispose() {}
}

/// Reads its settings through callbacks so changes apply at once.
class DeviceFeedback implements WheelFeedback {
  DeviceFeedback({required this.clickOn, required this.hapticsOn, required this.tapeOn, required this.stereo, required this.level});
  final bool Function() clickOn, hapticsOn, tapeOn;

  /// Whether it has knobs and heavy keys at the moment, rather than a wheel.
  final bool Function() stereo;

  /// From 0 to [SoundPart.levels].
  final int Function(SoundPart part) level;
  @override
  SoundPart? setting;
  final Stopwatch _since = Stopwatch()..start();
  int _lastTick = -1000, _lastKey = -1000, _lastSample = -1000, _take = 0;
  final Map<String, Future<_Sound>> _sounds = {};
  final Map<String, _Sound> _ready = {};
  _Sound? _onAir;
  int _asked = 0;

  @override
  void tick({bool volume = false}) {
    if (hapticsOn()) HapticFeedback.selectionClick();
    final now = _since.elapsedMilliseconds;
    // Faster than this it would be a buzz.
    if (now - _lastTick < 24) return;
    _lastTick = now;
    if (setting != null) return;
    _sound(!stereo() ? PressSound.wheel : (volume ? PressSound.volume : PressSound.scroll));
  }

  @override
  void press({bool back = false}) {
    if (hapticsOn()) HapticFeedback.lightImpact();
    if (_since.elapsedMilliseconds - _lastKey < 80) return;
    _sound(stereo() ? PressSound.key : (back ? PressSound.back : PressSound.press));
  }

  @override
  void keyDown() => _sound(PressSound.key);

  @override
  void keyUp() {
    _lastKey = _since.elapsedMilliseconds;
    _sound(PressSound.release);
  }

  @override
  void sample(int level) {
    switch (setting) {
      case null:
        return;
      case SoundPart.tape:
        _tape(TapeSound.stop, level / SoundPart.levels);
      case final part:
        final now = _since.elapsedMilliseconds;
        if (now - _lastSample < 60) return;
        _lastSample = now;
        _play(PressSound.values.firstWhere((s) => s.part == part), level);
    }
  }

  void _sound(PressSound what) {
    if (clickOn()) _play(what, level(what.part));
  }

  void _play(PressSound what, int level) {
    if (level <= 0) return;
    final volume = level.clamp(0, SoundPart.levels) / SoundPart.levels;
    // On Android each take needs a player of its own, so there are fewer.
    final takes = !Platform.isAndroid ? 3 : (what == PressSound.wheel ? 2 : 1);
    final asset = 'assets/${what.name}_${(_take = (_take + 1) % 3) % takes + 1}.wav';
    final ready = _ready[asset];
    if (ready != null) return ready.play(volume);
    if (_sounds.containsKey(asset)) return;
    // Too late for this one, but not for the next.
    (_sounds[asset] = _Sound.load(asset)).then((s) => _ready[asset] = s, onError: (Object e) {
      debugPrint('The sound of a press is unavailable: $e');
    });
  }

  @override
  void tape(TapeSound sound, double volume) =>
      _tape(sound, tapeOn() ? volume * level(SoundPart.tape).clamp(0, SoundPart.levels) / SoundPart.levels : 0);

  Future<void> _tape(TapeSound sound, double volume) async {
    final asked = ++_asked;
    if (volume <= 0) return _onAir?.stop();
    try {
      final next = await (_sounds[sound.asset] ??= _Sound.load(sound.asset));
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
    for (final s in _sounds.values) {
      s.then((s) => s.dispose()).ignore();
    }
  }
}

abstract interface class _Sound {
  void play(double volume);
  void stop();
  void dispose();

  static Future<_Sound> load(String asset) async {
    if (!Platform.isWindows) return _PlayerSound.load(asset);
    final data = await rootBundle.load(asset);
    return _WindowsSound(WindowsWav(Uint8List.fromList(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))));
  }
}

class _WindowsSound implements _Sound {
  _WindowsSound(this._wav);
  final WindowsWav _wav;
  double _volume = 1;

  @override
  void play(double volume) {
    if (volume != _volume) {
      stop();
      _wav.scale(_volume = volume);
    }
    WindowsVoices.instance.play(_wav);
  }

  @override
  void stop() => WindowsVoices.instance.stop(_wav);
  @override
  void dispose() => WindowsVoices.instance.close();
}

class _PlayerSound implements _Sound {
  _PlayerSound(this._player);
  final AudioPlayer _player;

  static Future<_PlayerSound> load(String asset) async {
    final p = AudioPlayer(handleInterruptions: false, androidApplyAudioAttributes: false, handleAudioSessionActivation: false);
    await p.setAsset(asset);
    return _PlayerSound(p);
  }

  @override
  void play(double volume) {
    _player.setVolume(volume).ignore();
    _player.seek(Duration.zero).then((_) => _player.play()).ignore();
  }

  @override
  void stop() => _player.pause().ignore();
  @override
  void dispose() => _player.dispose().ignore();
}
