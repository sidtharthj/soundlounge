/// Draws the pictures of the README, into build/shots/store_*. packaging/pictures.py puts them together.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/desktop/desktop_window.dart';
import 'package:soundlounge/device/skin.dart';
import 'package:soundlounge/screens/mixtapes.dart';
import 'package:soundlounge/screens/tracks.dart';

import '../ui/fakes.dart';
import '../ui/shots_test.dart' show playing, sideTitle;
import '../ui/support.dart';
import 'support.dart';

void main() {
  setUpAll(loadFonts);
  const pocket = Size(300, 469);

  Future<Rig> start(WidgetTester t, {int skin = 0}) async {
    desktopHousing = BigHousing(big: false);
    addTearDown(() => desktopHousing = null);
    final r = Rig()..fill();
    r.library.settings['skin'] = skin;
    await show(t, r, size: pocket, dpr: 2);
    return r;
  }

  void tape(Rig r) {
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 2, status: PlayerStatus.playing, label: sideTitle(m));
    r.player.position.value = const Duration(seconds: 120);
  }

  final scenes = <String, Future<void> Function(WidgetTester t, Rig r)>{
    'song': (t, r) async {
      playing(r);
      r.app.openNowPlaying();
    },
    'tape': (t, r) async {
      tape(r);
      r.app.openNowPlaying();
    },
    'search': (t, r) async {
      r.app.openSearch();
      await settle(t);
      await t.enterText(find.byType(EditableText), 'last bus');
      for (var i = 0; i < 14; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    },
    'home': (t, r) async => playing(r),
    'tapes': (t, r) async => unawaited(r.app.nav.push<void>('Mixtapes', (_) => const MixtapesScreen())),
  };
  for (final MapEntry(:key, :value) in scenes.entries) {
    testWidgets('README: $key', (t) async {
      final r = await start(t);
      await value(t, r);
      await settle(t);
      await shoot(t, 'store_$key');
    });
  }

  for (var i = 0; i < Skin.all.length; i++) {
    testWidgets('README: ${Skin.all[i].name}', (t) async {
      final r = await start(t, skin: i);
      i.isEven ? tape(r) : playing(r, index: i);
      r.app.openNowPlaying();
      await settle(t);
      await shoot(t, 'store_color_$i');
    });
  }

  for (final (name, liked) in const [('stereo', false), ('stereo_song', true)]) {
    testWidgets('README: $name', (t) async {
      final r = Rig()..fill();
      liked ? playing(r, label: 'Liked songs') : tape(r);
      await showBig(t, r, size: laptop, dpr: 1.25);
      liked ? unawaited(r.app.nav.push('Liked songs', (_) => const LikedScreen())) : r.app.openNowPlaying();
      await settle(t);
      await shoot(t, 'store_$name');
    });
  }

  testWidgets('README: a tape goes in, plays, and is turned over', (t) async {
    final r = await start(t), dir = Directory('build/shots/store_deck');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    openTape(r.app, 'a');
    await settle(t);
    await loadArt(t);
    var n = 0, song = 0;
    Future<void> film(int ms) async {
      for (var at = 0; at < ms; at += 70) {
        await t.pump(const Duration(milliseconds: 70));
        if (r.player.state.value.status == PlayerStatus.playing) {
          // A little faster than life, or nobody would see the reels fill.
          song += 1700;
          r.player.position.value = Duration(milliseconds: song);
        }
        final box = shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await t.runAsync(() async {
          final image = await box.toImage(pixelRatio: 2);
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          image.dispose();
          await File('${dir.path}/${'${n++}'.padLeft(3, '0')}.png').writeAsBytes(png.buffer.asUint8List());
        });
      }
    }

    await film(700);
    r.app.playTape(r.library.mixtapes.first, TapeSide.a);
    await film(3800);
    song = 0;
    r.app.deck.swap();
    await film(3700);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
