/// Cover art in the screen's four tones. Press and hold to see the original.
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import 'dither.dart';
import 'skin.dart';

typedef ArtLoader = Future<Uint8List> Function(String url);

/// Fetches covers and keeps recent ones in memory, both as bytes and as tone maps.
class ArtStore {
  ArtStore({ArtLoader? load}) : _load = load ?? _fetch;
  final ArtLoader _load;
  final _bytes = <String, Future<Uint8List>>{};
  final _tones = <(String, int), Future<Uint8List>>{};

  static const _maxSize = 4 * 1024 * 1024;

  /// More would take over 100 MB once unpacked, however small the file is.
  static const _maxPixels = 5000 * 5000;

  /// Covers come from YouTube. Asking anybody else, or something on the home network, could be the work
  /// of a prepared tape or backup.
  @visibleForTesting
  static bool isCover(Uri uri) =>
      uri.isScheme('https') &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      const {'img.youtube.com', 'i.ytimg.com'}.contains(uri.host);

  static Future<Uint8List> _fetch(String url) async {
    final uri = Uri.parse(url);
    if (!isCover(uri)) throw FormatException('not a YouTube cover', url);
    final client = http.Client();
    try {
      final ask = http.Request('GET', uri)..followRedirects = false;
      final res = await client.send(ask).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) throw http.ClientException('status ${res.statusCode}', uri);
      final out = BytesBuilder(copy: false);
      await for (final chunk in res.stream.timeout(const Duration(seconds: 12))) {
        out.add(chunk);
        if (out.length > _maxSize) throw http.ClientException('cover is too large', uri);
      }
      return out.takeBytes();
    } finally {
      client.close();
    }
  }

  Future<V> _cached<K, V>(Map<K, Future<V>> map, K key, int max, Future<V> Function() make) {
    final hit = map.remove(key);
    if (hit != null) return map[key] = hit;
    final made = map[key] = make();
    // A failure is not kept, so the cover gets another chance next time it is shown.
    made.then<void>((_) {}, onError: (_) {
      if (identical(map[key], made)) map.remove(key);
    });
    if (map.length > max) map.remove(map.keys.first);
    return made;
  }

  Future<Uint8List> original(String url) => _cached(_bytes, url, 10, () async => _checked(await _load(url)));

  static Future<Uint8List> _checked(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final info = await ui.ImageDescriptor.encoded(buffer);
    final pixels = info.width * info.height;
    info.dispose();
    buffer.dispose();
    if (pixels > _maxPixels) throw const FormatException('cover is too large');
    return bytes;
  }

  /// Tone map, [n] dots square. Falls back to a drawn cover when there is no usable picture.
  Future<Uint8List> tones(Track t, int n) async {
    final url = t.artUrl;
    if (url != null) {
      try {
        return await _cached(_tones, (url, n), 40, () async => _dither(await original(url), n));
      } catch (_) {
        // Drawn cover below.
      }
    }
    return _cached(_tones, (t.id, n), 40, () => compute(drawnCover, (stableSeed(t.id), n)));
  }

  static Future<Uint8List> _dither(Uint8List bytes, int n) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final info = await ui.ImageDescriptor.encoded(buffer);
    final wide = info.width >= info.height;
    final codec = await info.instantiateCodec(targetWidth: wide ? null : n, targetHeight: wide ? n : null);
    final image = (await codec.getNextFrame()).image;
    try {
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      return await compute(ditherRgba, (rgba, image.width, image.height, n));
    } finally {
      image.dispose();
      codec.dispose();
      info.dispose();
      buffer.dispose();
    }
  }
}

/// How many real pixels one layout unit covers, including the scaling of the dot screen.
class DotScale extends InheritedWidget {
  const DotScale({super.key, required this.scale, required super.child});
  final double scale;
  static double of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<DotScale>()?.scale ?? 1;
  @override
  bool updateShouldNotify(DotScale old) => old.scale != scale;
}

/// Picks a dot count so every dot is a whole number of real pixels, and the art fills [size] as well as it can.
({int cells, double size}) artGrid(double size, double scale) {
  var best = (cells: 64, size: size);
  var most = 0.0;
  for (final n in const [72, 80, 88, 96, 104, 112, 120]) {
    final k = (size * scale / n).floor();
    if (k < 1) continue;
    final s = n * k / scale;
    if (s > most + 1) {
      most = s;
      best = (cells: n, size: s);
    }
  }
  return best;
}

class DitheredArt extends StatefulWidget {
  const DitheredArt({super.key, required this.track, required this.size, required this.store, this.pixels = true});
  final Track track;
  final double size;
  final ArtStore store;

  /// False shows the original cover all the time.
  final bool pixels;
  @override
  State<DitheredArt> createState() => _DitheredArtState();
}

class _DitheredArtState extends State<DitheredArt> {
  ui.Image? _image;
  Uint8List? _original;
  Object? _want;
  bool _pressed = false;

  void _load() {
    final skin = SkinScope.of(context);
    final n = artGrid(widget.size, DotScale.of(context)).cells;
    final want = (widget.track.id, widget.track.artUrl, n, skin.name);
    if (want == _want) return;
    final sameSong = _want is (String, String?, int, String) && (_want! as (String, String?, int, String)).$1 == want.$1;
    _want = want;
    if (!sameSong) {
      _original = null;
      _image?.dispose();
      _image = null;
      if (widget.track.artUrl case final url?) {
        widget.store.original(url).then((b) {
          if (mounted && _want == want) setState(() => _original = b);
        }, onError: (_) {});
      }
    }
    unawaited(_paintTones(want, n, skin));
  }

  Future<void> _paintTones(Object want, int n, Skin skin) async {
    final map = await widget.store.tones(widget.track, n);
    if (!mounted || _want != want) return;
    // Tone 0 is the darkest, whichever way round the skin is.
    final byLight = [...skin.tones]..sort((a, b) => a.computeLuminance().compareTo(b.computeLuminance()));
    final rgba = Uint8List(n * n * 4);
    for (var i = 0; i < map.length; i++) {
      final c = byLight[map[i]].toARGB32();
      rgba[i * 4] = c >> 16 & 255;
      rgba[i * 4 + 1] = c >> 8 & 255;
      rgba[i * 4 + 2] = c & 255;
      rgba[i * 4 + 3] = 255;
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, n, n, ui.PixelFormat.rgba8888, done.complete);
    final image = await done.future;
    if (!mounted || _want != want) return image.dispose();
    setState(() {
      _image?.dispose();
      _image = image;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(DitheredArt old) {
    super.didUpdateWidget(old);
    _load();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    final size = artGrid(widget.size, DotScale.of(context)).size;
    final original = _original;
    final showOriginal = original != null && (_pressed || !widget.pixels);
    return Semantics(
      image: true,
      label: original == null ? 'Drawn cover' : 'Cover. Press and hold to see the original',
      child: GestureDetector(
        excludeFromSemantics: true,
        onTapDown: original == null ? null : (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onLongPressEnd: (_) => setState(() => _pressed = false),
        child: SizedBox.square(
          dimension: size,
          child: RepaintBoundary(
            child: showOriginal
                ? Image.memory(
                    original,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: (size * DotScale.of(context) * 1.5).round(),
                    errorBuilder: (_, _, _) => CustomPaint(painter: _ArtPainter(_image, skin.tones[1])),
                  )
                : CustomPaint(painter: _ArtPainter(_image, skin.tones[1])),
          ),
        ),
      ),
    );
  }
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.image, this.empty);
  final ui.Image? image;
  final Color empty;
  @override
  void paint(Canvas canvas, Size size) {
    final i = image;
    if (i == null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = empty);
      return;
    }
    canvas.drawImageRect(i, Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble()), Offset.zero & size,
        Paint()..filterQuality = FilterQuality.none);
  }

  @override
  bool shouldRepaint(_ArtPainter o) => o.image != image || o.empty != empty;
}
