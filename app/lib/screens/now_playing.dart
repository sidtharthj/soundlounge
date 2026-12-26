library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/device_nav.dart';
import '../device/dithered_art.dart';
import '../device/marquee.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../device/wheel_math.dart';
import '../stereo/stereo_scope.dart';
import '../youtube/stage_layout.dart';
import 'app.dart';
import 'deck_view.dart';
import 'mixtapes.dart';
import 'queue.dart';
import 'tracks.dart';

enum _Setting { volume, place }

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});
  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  bool _seeking = false;

  /// What the scroll knob changes instead of moving through the list.
  _Setting? _setting;

  /// Where the wheel is heading; sent to the player once it rests.
  final ValueNotifier<Duration?> _target = ValueNotifier(null);
  Timer? _send, _idle;
  WheelPort? _port;
  late App app;
  DevicePage? _page;
  final _list = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    app = AppScope.of(context);
    if (_page == null) {
      _page = PageScope.of(context).page;
      for (final l in [app.player.state, app.deck.motion, app.library]) {
        l.addListener(_nameLater);
      }
      _nameLater();
    }
    _port = _page!.port;
    _claim();
  }

  /// The strip at the top says which tape is in the deck. Not while something is being built.
  void _nameLater() => scheduleMicrotask(() {
        if (mounted) _page!.title.value = app.deck.loaded?.tape.title ?? 'Now playing';
      });

  void _claim() => _port!
    ..onTurn = _turn
    ..onSelect = _select
    ..onHold = _options
    ..onOptions = null
    ..onMenu = null;

  Duration get _length {
    final d = app.player.duration.value;
    return d > Duration.zero ? d : app.player.state.value.current?.duration ?? Duration.zero;
  }

  void _turn(WheelTurn t) {
    if (!_seeking) return app.input.turnVolume(t.detents);
    _turnPlace(t);
  }

  void _turnPlace(WheelTurn t) {
    final len = _length;
    if (len <= Duration.zero) return;
    final step = math.max(2000, len.inMilliseconds ~/ 120) * WheelTurn.accel(t.turnsPerSecond);
    final from = _target.value ?? app.player.position.value;
    _aim(Duration(milliseconds: (from.inMilliseconds + step * t.detents).clamp(0, len.inMilliseconds)));
    _restIdle();
  }

  void _aim(Duration to) {
    _target.value = to;
    _send?.cancel();
    _send = Timer(const Duration(milliseconds: 300), _commit);
  }

  Future<void> _commit() async {
    _send?.cancel();
    final to = _target.value;
    if (to == null) return;
    await app.attempt(() => app.player.seek(to));
    if (mounted && _target.value == to) _target.value = null;
  }

  void _restIdle() {
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 6), () => mounted ? setState(() => _seeking = false) : null);
  }

  void _select() {
    final s = app.player.state.value;
    if (s.current == null) return;
    if (s.status == PlayerStatus.failed) return wayOut(app, s).act();
    setState(() => _seeking = !_seeking);
    _seeking ? _restIdle() : _idle?.cancel();
    _commit();
  }

  void _options() {
    final t = app.player.state.value.current;
    if (t != null) app.nav.push<void>('Options', (_) => PlayingOptions(track: t));
  }

  @override
  void dispose() {
    for (final l in [app.player.state, app.deck.motion, app.library]) {
      l.removeListener(_nameLater);
    }
    _send?.cancel();
    _idle?.cancel();
    _target.dispose();
    final p = _port;
    if (p != null && p.onTurn == _turn) {
      p
        ..onTurn = null
        ..onSelect = null
        ..onHold = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.player.state, app.library, app.deck.motion]),
      builder: (context, _) {
        final s = app.player.state.value, t = s.current, stereo = StereoScope.of(context), moving = app.deck.motion.value != null;
        if (t == null && !moving) {
          return WheelList(
            header: const MessagePanel(
                glyph: Glyph.tape, title: 'Nothing playing', text: 'Find a song, or put on one of your mixtapes.'),
            rows: [
              WheelRow('Search', chevron: true, onSelect: app.openSearch),
              WheelRow('Mixtapes', chevron: true, onSelect: () => app.nav.push<void>('Mixtapes', (_) => const MixtapesScreen(), name: 'Mixtapes')),
              if (app.library.recent.isNotEmpty)
                WheelRow('Play the last song', onSelect: () => app.play(app.library.recent, 0, label: 'Recent')),
            ],
          );
        }
        if (stereo) return _onStereo(s, t);
        // Coming from the empty state, the list has let go of the wheel by now.
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _port?.onTurn == null ? _claim() : null);
        if (moving || t == null) return _handling(skin);
        final stage = StageScope.of(context);
        final room = stage?.height == 0 ? null : stage?.spot?.room;
        // Only while YouTube's picture needs the space.
        final tight = room != null && room != StageRoom.full;
        if (room == StageRoom.bare) return const SizedBox();
        return Padding(
          padding: EdgeInsets.fromLTRB(14, room?.above ?? 12, 14, room == StageRoom.title ? 1 : (tight ? 4 : 8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: room == null ? _picture(skin, s, t) : _beside(skin, s, stage!.height)),
            SizedBox(height: tight ? room.above : 8),
            _titles(skin, s, t, short: tight),
            if (!tight) const SizedBox(height: 6),
            if (s.status == PlayerStatus.failed)
              _failed(skin, s)
            else if (app.deck.ended)
              _sideEnded()
            else if (room != StageRoom.title)
              _progress(skin, s, t, short: tight),
          ]),
        );
      },
    );
  }

  /// The tape going in, being turned over or rewound: nothing else matters for that moment.
  Widget _handling(Skin skin) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(children: [
          Expanded(child: LayoutBuilder(builder: (_, box) => Center(child: DeckView(app: app, size: DeckView.sizeFor(box.biggest))))),
          const SizedBox(height: 10),
          Text(deckLine(app), style: pixelText(skin.ink, 22, weight: 600), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      );

  /// In place of the progress bar, which has nothing more to say.
  Widget _sideEnded() {
    final all = deckActions(app);
    return Row(children: [
      for (final (i, a) in all.indexed) ...[
        if (i > 0) const SizedBox(width: 10),
        Expanded(child: ScreenButton(a.label, filled: i == 0, onTap: a.act)),
      ],
    ]);
  }

  /// The song itself is on the station display there, so this page is for what can be done with it.
  /// Volume and place can be set here too, for those who only use the keys.
  /// With a tape in it, the deck takes half of the display.
  Widget _onStereo(PlayerSnapshot s, Track? t) {
    final list = _stereoList(s, t);
    if (app.deck.loaded == null) return list;
    return LayoutBuilder(builder: (context, box) {
      final ink = SkinScope.of(context).ink, deck = TapePanel(app: app);
      return box.maxWidth >= 560 && box.maxWidth > box.maxHeight * 1.1
          ? Row(children: [
              SizedBox(width: (box.maxWidth * 0.54).roundToDouble(), child: deck),
              Container(width: 2, color: ink),
              Expanded(child: list),
            ])
          : Column(children: [
              SizedBox(height: (box.maxHeight * 0.5).roundToDouble(), child: deck),
              Container(height: 2, color: ink),
              Expanded(child: list),
            ]);
    });
  }

  Widget _stereoList(PlayerSnapshot s, Track? t) => ListenableBuilder(
        listenable: Listenable.merge([app.player.sleepRemaining, _target]),
        builder: (_, _) => WheelList(
          key: _list,
          onTurn: (turn) {
            switch (_setting) {
              case null:
                return false;
              case _Setting.volume:
                app.input.turnVolume(turn.detents);
              case _Setting.place:
                _turnPlace(turn);
            }
            return true;
          },
          onMenu: () {
            if (_setting == null) return false;
            setState(() => _setting = null);
            return true;
          },
          rows: [
            if (s.status == PlayerStatus.failed) ...[
              WheelRow(wayOut(app, s).label, onSelect: wayOut(app, s).act),
              if (s.index + 1 < s.queue.length) WheelRow('Skip this song', onSelect: () => app.attempt(app.player.next)),
            ],
            // Not twice, when it is the way out already.
            if (t == null) ...tapeRows(app) else ...playingRows(app, t).where((r) => s.status != PlayerStatus.failed || r.label != wayOut(app, s).label),
            _settingRow('Volume', _Setting.volume, '${(s.volume * 100).round()}'),
            if (_length > Duration.zero)
              _settingRow('Place in the song', _Setting.place, clock(_target.value ?? app.player.position.value)),
          ],
        ),
      );

  WheelRow _settingRow(String label, _Setting what, String value) {
    final on = _setting == what;
    return WheelRow(label,
        detail: on ? '< $value >' : (what == _Setting.volume ? value : null),
        semantics: on ? '$label, $value, turn to change' : '$label, $value',
        onSelect: () => setState(() => _setting = on ? null : what));
  }

  /// YouTube's picture lies over the empty part; see [StageView].
  Widget _beside(Skin skin, PlayerSnapshot s, double height) => Align(
        alignment: Alignment.topRight,
        child: SizedBox(height: height, child: _volume(skin, s)),
      );

  Widget _volume(Skin skin, PlayerSnapshot s) => Semantics(
        slider: true,
        label: 'Volume',
        value: '${(s.volume * 100).round()} percent',
        child: SizedBox(
          width: 24,
          height: double.infinity,
          child: Column(children: [
            PixelIcon(Glyph.speaker, color: skin.ink),
            const SizedBox(height: 6),
            Expanded(
              child: StepBar(
                vertical: true,
                active: !_seeking,
                value: s.volume,
                on: skin.ink,
                off: skin.tones[1],
                onChanged: (v) => app.player.setVolume((v * 32).round() / 32),
              ),
            ),
          ]),
        ),
      );

  Widget _picture(Skin skin, PlayerSnapshot s, Track t) {
    final on = app.deck.playing;
    return LayoutBuilder(builder: (context, box) {
      final volume = _volume(skin, s);
      final Widget main;
      double height;
      if (on != null) {
        final deck = DeckView.sizeFor(Size(box.maxWidth - 40, box.maxHeight));
        height = deck.height;
        // Room to spare goes to the side laid flat, so the end of the tape is in view.
        final strip = box.maxHeight - height >= 28;
        if (strip) height += 28;
        main = Expanded(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: deck.width,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                DeckView(app: app, size: deck),
                if (strip) ...[
                  const SizedBox(height: 14),
                  TapeProgress(app: app),
                ],
              ]),
            ),
          ),
        );
      } else {
        final want = math.min(box.maxHeight, box.maxWidth - 40);
        height = artGrid(want, DotScale.of(context)).size;
        main = Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            DitheredArt(track: t, size: want, store: app.art, pixels: app.library.setting('pixelArt', true)),
            if (box.maxWidth - height > 96)
              Expanded(child: Padding(padding: const EdgeInsets.only(left: 14, right: 8), child: _counter(skin, s))),
          ]),
        );
      }
      return Align(
        alignment: Alignment.topLeft,
        child: SizedBox(height: math.min(height, box.maxHeight), child: Row(children: [main, volume])),
      );
    });
  }

  /// The place in the queue, set large like a disc player's track number.
  Widget _counter(Skin skin, PlayerSnapshot s) => LayoutBuilder(builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        // Left out from the bottom up when the screen is short.
        final icons = box.maxHeight >= 74 + 22 * scale, from = box.maxHeight >= 100 + 80 * scale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topLeft,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s.index + 1}'.padLeft(2, '0'),
                      textScaler: TextScaler.noScaling, style: pixelText(skin.ink, 46, weight: 600, height: 0.95)),
                  Text('of ${s.queue.length}', style: pixelText(skin.ink, 18)),
                ]),
              ),
            ),
            if (icons) const Spacer(),
            if (from && s.sourceLabel != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(s.sourceLabel!,
                    style: readingText(skin.ink, size: 14.5, height: 1.2), maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
            if (icons)
              Wrap(spacing: 10, runSpacing: 8, children: [
                if (s.shuffle) Semantics(label: 'Shuffle on', child: PixelIcon(Glyph.shuffle, color: skin.ink)),
                if (s.loop != LoopMode.off)
                  Semantics(
                    label: s.loop == LoopMode.one ? 'Repeating this song' : 'Repeating all',
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      PixelIcon(Glyph.loop, color: skin.ink),
                      if (s.loop == LoopMode.one) Text(' 1', style: pixelText(skin.ink, 18, height: 1)),
                    ]),
                  ),
              ]),
          ],
        );
      });

  Widget _titles(Skin skin, PlayerSnapshot s, Track t, {bool short = false}) {
    final liked = app.library.isLiked(t.id), on = app.deck.loaded;
    return LayoutBuilder(builder: (context, box) => Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Marquee(t.title, style: pixelText(skin.ink, 25, weight: 600)),
          if (!short)
            Row(children: [
              Expanded(child: Text(t.artist, style: readingText(skin.ink, size: 16), maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (on != null && s.shuffle)
                Semantics(label: 'Shuffle on', child: Padding(padding: const EdgeInsets.only(left: 6), child: PixelIcon(Glyph.shuffle, color: skin.ink))),
              if (on != null) Text(' Side ${sideName(on.side)}', style: pixelText(skin.ink, 18, height: 1.1)),
            ]),
        ]),
      ),
      if (on != null)
        ScreenTap(
            label: 'Swap to side ${sideName(otherSide(on.side))}',
            onTap: app.deck.swap,
            child: PixelIcon(Glyph.swap, color: skin.ink)),
      // Still under options where there is no room for it.
      if (on == null || box.maxWidth >= 340)
        ScreenTap(label: liked ? 'Unlike' : 'Like', onTap: () => app.like(t), child: PixelIcon(liked ? Glyph.heart : Glyph.heartOff, color: skin.ink)),
      ScreenTap(label: 'Options', onTap: _options, child: PixelIcon(Glyph.more, color: skin.ink)),
    ]));
  }

  Widget _progress(Skin skin, PlayerSnapshot s, Track t, {bool short = false}) => ListenableBuilder(
        listenable: Listenable.merge([app.player.position, app.player.duration, _target]),
        builder: (context, _) {
          final len = _length, at = _target.value ?? app.player.position.value;
          final v = len > Duration.zero ? at.inMilliseconds / len.inMilliseconds : 0.0;
          final style = pixelText(skin.ink, 18);
          final loading = s.status == PlayerStatus.loading;
          return Column(children: [
            SizedBox(
              height: 26,
              child: StepBar(
                value: v,
                active: _seeking,
                on: skin.ink,
                off: skin.tones[1],
                semanticLabel: 'Progress',
                semanticValue: '${clock(at)} of ${clock(len)}',
                onChanged: len > Duration.zero ? (v) => _aim(len * v) : null,
              ),
            ),
            if (!short) const SizedBox(height: 2),
            if (!short) Row(children: [
              Expanded(child: Text(clock(at), style: style, maxLines: 1)),
              if (loading)
                const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: BusyBlocks(count: 5))
              else if (_seeking)
                Container(
                  color: skin.ink,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                  child: Text('Seek', style: pixelText(skin.bg, 18)),
                ),
              Expanded(
                child: Text(len > Duration.zero ? '-${clock(len - at)}' : '', style: style, maxLines: 1, textAlign: TextAlign.right),
              ),
            ]),
          ]);
        },
      );

  Widget _failed(Skin skin, PlayerSnapshot s) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2, right: 10), child: PixelIcon(Glyph.warn, color: skin.ink)),
          Expanded(
            child: Text(s.failure?.message ?? 'This song could not be played.',
                style: readingText(skin.ink), maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Flexible(child: ScreenButton(wayOut(app, s).label, filled: true, onTap: wayOut(app, s).act)),
          if (s.index + 1 < s.queue.length) ...[
            const SizedBox(width: 10),
            ScreenButton('Skip', onTap: () => app.attempt(app.player.next)),
          ],
        ]),
      ]);
}

/// What to do about a song that failed. Asking again does not help with one YouTube will not play here,
/// but its own page does.
({String label, VoidCallback act}) wayOut(App app, PlayerSnapshot s) {
  final t = s.current;
  return t != null && t.isYouTube && t.link != null && s.failure?.kind == FailureKind.unavailable
      ? (label: 'Open in YouTube', act: () => openOnYouTube(app, t))
      : (label: 'Try again', act: () => app.attempt(app.player.retry));
}

/// Opens the song's own page, where YouTube can always play it.
Future<void> openOnYouTube(App app, Track t) async {
  final uri = Uri.tryParse(t.link ?? '');
  if (uri == null || !await app.system.openLink(uri)) {
    app.nav.say('No browser could open the page. You can copy the link under credit.');
  }
}

/// A 44 pixel touch target around a small icon.
class ScreenTap extends StatelessWidget {
  const ScreenTap({super.key, required this.label, required this.onTap, required this.child});
  final String label;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () {
            AppScope.of(context).feedback.press();
            onTap();
          },
          child: SizedBox(width: 44, height: 44, child: Center(child: child)),
        ),
      );
}

class ScreenButton extends StatelessWidget {
  const ScreenButton(this.label, {super.key, required this.onTap, this.filled = false});
  final String label;
  final VoidCallback onTap;
  final bool filled;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          AppScope.of(context).feedback.press();
          onTap();
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(color: filled ? skin.ink : skin.bg, border: Border.all(color: skin.ink, width: 2)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, style: pixelText(filled ? skin.bg : skin.ink, 19)),
          ),
        ),
      ),
    );
  }
}

class PlayingOptions extends StatelessWidget {
  const PlayingOptions({super.key, required this.track});

  /// Stays the same when the next song starts, so that a press never lands on another song.
  final Track track;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), p = app.player;
    return ListenableBuilder(
      listenable: Listenable.merge([p.state, p.sleepRemaining, app.library, app.deck.motion]),
      builder: (_, _) => WheelList(header: SongHeading(track), rows: playingRows(app, track)),
    );
  }
}

List<WheelRow> tapeRows(App app) =>
    [for (final a in deckActions(app)) WheelRow(a.label, glyph: a.glyph, detail: a.detail, onSelect: a.act)];

List<WheelRow> playingRows(App app, Track track) {
  final p = app.player, s = p.state.value, sleep = p.sleepRemaining.value;
  final on = app.deck.loaded;
  return [
    ...tapeRows(app),
    if (on != null) WheelRow('Open the mixtape', glyph: Glyph.tape, chevron: true, onSelect: () => openTape(app, on.tape.id)),
    WheelRow('Queue',
        detail: s.queue.isEmpty ? 'Empty' : '${s.index + 1} of ${s.queue.length}', chevron: true, onSelect: () => openQueue(app)),
    if (track.isYouTube && track.link != null) WheelRow('Open in YouTube', onSelect: () => openOnYouTube(app, track)),
    ...songActions(app, track),
    WheelRow('Shuffle', detail: s.shuffle ? 'On' : 'Off', onSelect: app.toggleShuffle),
    WheelRow('Repeat', detail: repeats(app), onSelect: () => turnRepeat(app)),
    WheelRow('Sleep timer', detail: sleep == null ? 'Off' : '${sleep.inMinutes + 1} min', chevron: true, onSelect: () => openSleep(app)),
  ];
}

void openQueue(App app) => app.nav.push<void>('Queue', (_) => const QueueScreen(), name: 'queue');
void openSleep(App app) => app.nav.push<void>('Sleep timer', (_) => const SleepScreen(), name: 'sleep');

/// What is repeated, in a word or two.
String repeats(App app) => switch (app.player.state.value.loop) {
      LoopMode.off => 'Off',
      LoopMode.one => 'This song',
      LoopMode.all => switch (app.deck.loaded?.tape) {
          null => 'All',
          final m when m.sideA.isEmpty || m.sideB.isEmpty => 'This side',
          _ => 'Both sides',
        },
    };

/// Off, all, this song, and round again.
void turnRepeat(App app) =>
    app.attempt(() => app.player.setLoop(LoopMode.values[(app.player.state.value.loop.index + 1) % LoopMode.values.length]));

class SleepScreen extends StatefulWidget {
  const SleepScreen({super.key});
  @override
  State<SleepScreen> createState() => _SleepScreenState();
}

class _SleepScreenState extends State<SleepScreen> {
  int? _chosen;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), left = app.player.sleepRemaining;
    void set(int? minutes) {
      setState(() => _chosen = minutes);
      app.player.setSleepTimer(minutes == null ? null : Duration(minutes: minutes));
      app.nav.say(minutes == null ? 'The sleep timer is off.' : 'Music stops in $minutes minutes.');
    }

    return ValueListenableBuilder(
      valueListenable: left,
      builder: (_, now, _) => WheelList(rows: [
        WheelRow('Off', glyph: now == null ? Glyph.check : null, onSelect: () => set(null)),
        for (final m in const [10, 20, 30, 45, 60, 90])
          WheelRow('$m minutes',
              glyph: now != null && _chosen == m ? Glyph.check : null,
              detail: now != null && _chosen == m ? '${now.inMinutes + 1} min left' : null,
              onSelect: () => set(m)),
      ]),
    );
  }
}
