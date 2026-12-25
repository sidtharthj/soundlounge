/// Draws the stereo with the real fonts into build/shots/, to be looked at.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/desktop/desktop_window.dart';
import 'package:soundlounge/device/skin.dart';
import 'package:soundlounge/screens/home.dart';
import 'package:soundlounge/screens/tracks.dart';

import '../ui/fakes.dart';
import '../ui/shots_test.dart' show screens, youTubeSongs, playing, sideTitle;
import '../ui/support.dart';
import '../youtube/fake_stage.dart';
import 'support.dart';

/// What can be playing.
final Map<String, void Function(Rig r)> tunes = {
  'nothing': (_) {},
  'youtube': (r) {
    r.player.put(queue: youTubeSongs, index: 0, status: PlayerStatus.playing, label: 'Search: hits');
    r.player.position.value = const Duration(seconds: 83);
  },
  'file': playing,
  'tape': (r) {
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 2, status: PlayerStatus.playing, label: sideTitle(m));
    r.player.position.value = const Duration(seconds: 120);
  },
  'long': (r) {
    r.player.put(queue: songs, index: 1, status: PlayerStatus.playing, label: 'Songs for the long way round the bay', shuffle: true, loop: LoopMode.one);
    r.player.position.value = const Duration(seconds: 301);
    r.player.sleepRemaining.value = const Duration(minutes: 27);
  },
};

void main() {
  setUpAll(loadFonts);

  Rig rig(String tune) {
    final r = Rig(youtube: FakeStage()..active.value = tune == 'youtube')..fill();
    tunes[tune]!(r);
    return r;
  }

  Future<void> picture(WidgetTester t, String name, String tune,
      {Size size = laptop, double dpr = 1, double text = 1, int skin = 0, String page = 'home'}) async {
    final r = rig(tune);
    r.library.settings['skin'] = skin;
    await showBig(t, r, size: size, dpr: dpr, text: text);
    if (page != 'home') {
      page == 'liked' ? homeEntries(r.app).firstWhere((e) => e.title == 'Liked songs').open(r.app) : await screens[page]!(t, r);
      await settle(t);
    }
    if (page != 'now_error' && page != 'now_youtube_error') tunes[tune]!(r);
    await settle(t);
    await shoot(t, 'stereo_$name');
    expect(t.takeException(), isNull);
  }

  for (final tune in tunes.keys) {
    testWidgets('picture of the stereo playing $tune', (t) => picture(t, tune, tune));
  }
  for (final (name, size, dpr) in const [
    ('1024x576', Size(1024, 576), 1.5),
    ('1920x1080', Size(1920, 1080), 1.0),
    ('2560x1080', Size(2560, 1080), 1.0),
    ('3840x2160', Size(3840, 2160), 1.0),
    ('4k_dpr2', Size(1920, 1080), 2.0),
    ('1080x1920', Size(1080, 1920), 1.0),
    ('1280x1024', Size(1280, 1024), 1.0),
  ]) {
    testWidgets('picture of the stereo at $name', (t) => picture(t, name, 'youtube', size: size, dpr: dpr, page: 'liked'));
  }
  for (var i = 0; i < Skin.all.length; i++) {
    testWidgets('picture of the stereo in ${Skin.all[i].name}',
        (t) => picture(t, 'skin_$i', i.isEven ? 'file' : 'tape', skin: i, page: 'liked'));
  }
  for (final page in const ['now', 'search', 'search_results', 'tape', 'tape_new', 'settings', 'now_error', 'now_youtube_error']) {
    testWidgets('picture of $page on the stereo', (t) => picture(t, 'page_$page', 'file', page: page));
  }
  for (final (name, size) in const [('tape_now', laptop), ('tape_now_1024', Size(1024, 576)), ('tape_now_tall', Size(1080, 1920)), ('tape_now_4k', Size(3840, 2160))]) {
    testWidgets('picture of $name', (t) => picture(t, name, 'tape', size: size, page: 'now_tape'));
  }
  testWidgets('picture of large text', (t) => picture(t, 'text', 'long', text: 1.5, page: 'liked'));
  testWidgets('picture of large text on a small screen',
      (t) => picture(t, 'text_1024', 'long', size: const Size(1024, 576), dpr: 1.5, text: 1.5, page: 'liked'));
  testWidgets('picture of a notice', (t) async {
    final r = rig('youtube');
    await showBig(t, r);
    unawaited(r.app.nav.push('Liked songs', (_) => const LikedScreen()));
    await settle(t);
    r.app.nav.say('Added to the queue.');
    await shoot(t, 'stereo_notice');
  });
  for (final (name, size, skin) in const [
    ('small', Size(250, 336), 0),
    ('silver', Size(420, 800), 4),
    ('white', Size(420, 800), 5),
  ]) {
    testWidgets('picture of the pocket player with its window buttons, $name', (t) async {
      desktopHousing = BigHousing(big: false);
      addTearDown(() => desktopHousing = null);
      final r = rig('file');
      r.library.settings['skin'] = skin;
      await show(t, r, size: size, dpr: 2);
      await screens['liked']!(t, r);
      await settle(t);
      await shoot(t, 'pocket_$name');
    });
  }
}
