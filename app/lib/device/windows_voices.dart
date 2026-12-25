/// Plays short sounds from memory on Windows, several at once. Windows' own one-line way of playing a wav
/// cuts off the sound before, and a media player starts too late for a click.
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

typedef _Handle = IntPtr;

class _Winmm {
  _Winmm() : _lib = DynamicLibrary.open('winmm.dll');
  final DynamicLibrary _lib;
  late final open = _lib.lookupFunction<Uint32 Function(Pointer<Uint8>, Uint32, Pointer<Uint8>, IntPtr, IntPtr, Uint32),
      int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, int, int)>('waveOutOpen');
  late final prepare = _header('waveOutPrepareHeader');
  late final unprepare = _header('waveOutUnprepareHeader');
  late final write = _header('waveOutWrite');
  late final reset = _lib.lookupFunction<Uint32 Function(_Handle), int Function(int)>('waveOutReset');
  late final close = _lib.lookupFunction<Uint32 Function(_Handle), int Function(int)>('waveOutClose');
  int Function(int, Pointer<Uint8>, int) _header(String name) => _lib
      .lookupFunction<Uint32 Function(_Handle, Pointer<Uint8>, Uint32), int Function(int, Pointer<Uint8>, int)>(name);
}

/// Memory that Windows may read at any time, so it is never given back.
Pointer<Uint8> _keep(int bytes) {
  final p = _alloc(0x40, bytes);
  if (p == nullptr) throw StateError('no memory for the sound');
  return p;
}

final _alloc = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<Pointer<Uint8> Function(Uint32, IntPtr), Pointer<Uint8> Function(int, int)>('LocalAlloc');

/// One wav: 16 bits, one channel, with the usual header of 44 bytes.
class WindowsWav {
  WindowsWav(this._file)
      : rate = ByteData.sublistView(_file).getUint32(24, Endian.little),
        length = _file.length - 44,
        samples = _keep(_file.length - 44) {
    scale(1);
  }
  final Uint8List _file;
  final int rate, length;
  final Pointer<Uint8> samples;

  /// There is no volume for a single sound, so the samples themselves are made softer. Not while it plays.
  void scale(double volume) {
    final from = ByteData.sublistView(_file, 44), to = ByteData.sublistView(samples.asTypedList(length));
    for (var i = 0; i + 1 < length; i += 2) {
      to.setInt16(i, (from.getInt16(i, Endian.little) * volume).round(), Endian.little);
    }
  }
}

class _Voice {
  _Voice(this.handle, this.rate);
  final int handle, rate;
  WindowsWav? wav;
  int since = 0;

  // WAVEHDR on 64 bits: data, length, recorded, user, flags, loops, next, reserved.
  static const size = 48, _flags = 24, _done = 1;
  final Pointer<Uint8> header = _keep(size);
  ByteData get _view => ByteData.sublistView(header.asTypedList(size));
  bool get busy => wav != null && _view.getUint32(_flags, Endian.little) & _done == 0;

  void fill(WindowsWav w) {
    header.asTypedList(size).fillRange(0, size, 0);
    _view
      ..setUint64(0, w.samples.address, Endian.little)
      ..setUint32(8, w.length, Endian.little);
  }
}

class WindowsVoices {
  WindowsVoices._();
  static final instance = WindowsVoices._();

  static const _most = 5;

  /// An open voice keeps the sound card awake.
  static const _rest = Duration(seconds: 12);
  final _api = _Winmm();
  final List<_Voice> _voices = [];
  int _count = 0;
  Timer? _idle;

  /// Opening takes Windows up to a tenth of a second, so it is done beside the app, one at a time.
  bool _opening = false;

  void play(WindowsWav wav) {
    _idle?.cancel();
    _idle = Timer(_rest, close);
    final voice = _free(wav.rate);
    if (voice != null) return _playOn(voice, wav);
    if (_opening) return;
    _opening = true;
    final asked = Stopwatch()..start();
    _open(wav.rate).then((v) {
      _opening = false;
      if (v == null) return;
      _voices.add(v);
      // Later than this it no longer belongs to the press.
      if (asked.elapsedMilliseconds < 250) _playOn(v, wav);
    }, onError: (Object _) {
      _opening = false;
    });
  }

  void _playOn(_Voice voice, WindowsWav wav) {
    if (voice.wav != null) _api.unprepare(voice.handle, voice.header, _Voice.size);
    voice
      ..fill(wav)
      ..wav = wav
      ..since = ++_count;
    if (_api.prepare(voice.handle, voice.header, _Voice.size) != 0 || _api.write(voice.handle, voice.header, _Voice.size) != 0) {
      // Its device is gone, for example a headset that was unplugged.
      _drop(voice);
    }
  }

  void stop(WindowsWav wav) {
    for (final v in _voices) {
      if (v.wav == wav && v.busy) _api.reset(v.handle);
    }
  }

  /// Null when one has to be opened first.
  _Voice? _free(int rate) {
    final same = _voices.where((v) => v.rate == rate).toList();
    for (final v in same) {
      if (!v.busy) return v;
    }
    if (_voices.length >= _most && same.isEmpty) _drop(_voices.first);
    if (same.isEmpty || (_voices.length < _most && !_opening)) return null;
    final oldest = same.reduce((a, b) => a.since < b.since ? a : b);
    _api.reset(oldest.handle);
    return oldest;
  }

  static Future<_Voice?> _open(int rate) async {
    final handle = await Isolate.run(() => _openHandle(rate));
    return handle == null ? null : _Voice(handle, rate);
  }

  static int? _openHandle(int rate) {
    final format = _keep(18), opened = _keep(8);
    // WAVEFORMATEX: plain samples, one channel, rate, bytes per second, bytes per sample, bits.
    ByteData.sublistView(format.asTypedList(18))
      ..setUint16(0, 1, Endian.little)
      ..setUint16(2, 1, Endian.little)
      ..setUint32(4, rate, Endian.little)
      ..setUint32(8, rate * 2, Endian.little)
      ..setUint16(12, 2, Endian.little)
      ..setUint16(14, 16, Endian.little);
    return _Winmm().open(opened, 0xFFFFFFFF, format, 0, 0, 0) == 0 ? opened.cast<IntPtr>().value : null;
  }

  void _drop(_Voice v) {
    _voices.remove(v);
    final handle = v.handle, header = v.wav == null ? 0 : v.header.address;
    Isolate.run(() => _closeHandle(handle, header)).ignore();
  }

  static void _closeHandle(int handle, int header) {
    final api = _Winmm()..reset(handle);
    if (header != 0) api.unprepare(handle, Pointer.fromAddress(header), _Voice.size);
    api.close(handle);
  }

  void close() {
    _idle?.cancel();
    for (final v in [..._voices]) {
      _drop(v);
    }
  }
}
