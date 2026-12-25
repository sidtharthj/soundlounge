library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/cassette.dart';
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
import 'mixtapes.dart';
import 'queue.dart';
import 'tracks.dart';

/// Works out which tape and side is playing, if any.
({Mixtape tape, TapeSide side})? playingTape(Library lib, PlayerSnapshot s) {
  final label = s.sourceLabel, now = s.current;
  if (label == null || now == null) return null;
  for (final m in lib.mixtapes) {
    for (final side in TapeSide.values) {
      if (label == sideLabel(m, side) && m.side(side).contains(now)) return (tape: m, side: side);
    }
  }
  return null;
}

/// Tape used before the current song, for the reels and the playhead.
Duration tapeBefore(Mixtape m, TapeSide side, Track now) =>
    m.side(side).takeWhile((t) => t != now).fold(Duration.zero, (a, t) => a + t.duration);

enum _Setting { volume, place }

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});
  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  bool _seeking = false;

  /// What the tuning knob changes instead of moving through the list.
  _Setting? _setting;

  /// Where the wheel is heading; sent to the player once it rests.
  final ValueNotifier<Duration?> _target = ValueNotifier(null);
  Timer? _send, _idle;
  WheelPort? _port;
  late App app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    app = AppScope.of(context);
    _port = PageScope.of(context).page.port;
    _claim();
  }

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
      listenable: Listenable.merge([app.player.state, app.library]),
      builder: (context, _) {
        final s = app.player.state.value, t = s.current;
        if (t == null) {
          return WheelList(
            header: const MessagePanel(
                glyph: Glyph.tape, title: 'Nothing playing', text: 'Find a song, or put on one of your tapes.'),
            rows: [
              WheelRow('Search', chevron: true, onSelect: app.openSearch),
              WheelRow('Mixtapes', chevron: true, onSelect: () => app.nav.push<void>('Mixtapes', (_) => const MixtapesScreen(), name: 'Mixtapes')),
              if (app.library.recent.isNotEmpty)
                WheelRow('Play the last song', onSelect: () => app.play(app.library.recent, 0, label: 'Recent')),
            ],
          );
        }
        if (StereoScope.of(context)) return _onStereo(s, t);
        // Coming from the empty state, the list has let go of the wheel by now.
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _port?.onTurn == null ? _claim() : null);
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
            else if (room != StageRoom.title)
              _progress(skin, s, t, short: tight),
          ]),
        );
      },
    );
  }

  /// The song itself is on the station display there, so this page is for what can be done with it.
  /// Volume and place can be set here too, for those who only use the keys.
  Widget _onStereo(PlayerSnapshot s, Track t) => ListenableBuilder(
        listenable: Listenable.merge([app.player.sleepRemaining, _target]),
        builder: (_, _) => WheelList(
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
            ...playingRows(app, t).where((r) => s.status != PlayerStatus.failed || r.label != wayOut(app, s).label),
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
    final on = playingTape(app.library, s);
    return LayoutBuilder(builder: (context, box) {
      final volume = _volume(skin, s);
      final Widget main;
      double height;
      if (on != null) {
        // Widest cassette that fits both ways, in whole dots.
        final w = Cassette.widthFor(math.min(box.maxWidth - 40, box.maxHeight * 92 / 56));
        height = Cassette.heightFor(w);
        final before = tapeBefore(on.tape, on.side, t);
        final songs = on.tape.side(on.side);
        // Room to spare goes to the side laid flat, so the end of the tape is in view.
        final strip = box.maxHeight - height >= 28;
        if (strip) height += 28;
        main = Expanded(
          child: Align(
            alignment: Alignment.topLeft,
            child: ValueListenableBuilder(
              valueListenable: app.player.position,
              builder: (_, pos, _) {
                final at = (before + pos).inMilliseconds / on.tape.sideLength.inMilliseconds;
                return SizedBox(
                  width: w,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Cassette(
                      title: on.tape.title,
                      label: tapeLabel(on.tape.labelColor),
                      side: sideName(on.side),
                      minutes: on.tape.minutes,
                      width: w,
                      wound: at,
                      turning: s.status == PlayerStatus.playing,
                    ),
                    if (strip) ...[
                      const SizedBox(height: 14),
                      TapeStrip(
                        songs: [for (final t in songs) t.duration],
                        total: on.tape.sideLength,
                        playing: songs.indexOf(t),
                        head: at.clamp(0, 1),
                      ),
                    ],
                  ]),
                );
              },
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
    final liked = app.library.isLiked(t.id);
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Marquee(t.title, style: pixelText(skin.ink, 25, weight: 600)),
          if (!short) Text(t.artist, style: readingText(skin.ink, size: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      ),
      ScreenTap(label: liked ? 'Unlike' : 'Like', onTap: () => app.like(t), child: PixelIcon(liked ? Glyph.heart : Glyph.heartOff, color: skin.ink)),
      ScreenTap(label: 'Options', onTap: _options, child: PixelIcon(Glyph.more, color: skin.ink)),
    ]);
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
          onTap: onTap,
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
        onTap: onTap,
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
      listenable: Listenable.merge([p.state, p.sleepRemaining, app.library]),
      builder: (_, _) => WheelList(header: SongHeading(track), rows: playingRows(app, track)),
    );
  }
}

List<WheelRow> playingRows(App app, Track track) {
  final p = app.player, s = p.state.value, sleep = p.sleepRemaining.value;
  return [
    WheelRow('Queue',
        detail: s.queue.isEmpty ? 'Empty' : '${s.index + 1} of ${s.queue.length}', chevron: true, onSelect: () => openQueue(app)),
    if (track.isYouTube && track.link != null) WheelRow('Open in YouTube', onSelect: () => openOnYouTube(app, track)),
    ...songActions(app, track),
    WheelRow('Shuffle', detail: s.shuffle ? 'On' : 'Off', onSelect: () => app.attempt(() => p.setShuffle(!s.shuffle))),
    WheelRow('Repeat',
        detail: switch (s.loop) { LoopMode.off => 'Off', LoopMode.all => 'All', LoopMode.one => 'This song' },
        onSelect: () => turnRepeat(app)),
    WheelRow('Sleep timer', detail: sleep == null ? 'Off' : '${sleep.inMinutes + 1} min', chevron: true, onSelect: () => openSleep(app)),
  ];
}

void openQueue(App app) => app.nav.push<void>('Queue', (_) => const QueueScreen(), name: 'queue');
void openSleep(App app) => app.nav.push<void>('Sleep timer', (_) => const SleepScreen(), name: 'sleep');

/// Off, all, this song, and round again.
void turnRepeat(App app) =>
    app.attempt(() => app.player.setLoop(LoopMode.values[(app.player.state.value.loop.index + 1) % LoopMode.values.length]));

class SleepScreen extends StatelessWidget {
  const SleepScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    void set(int? minutes) {
      app.player.setSleepTimer(minutes == null ? null : Duration(minutes: minutes));
      app.nav.pop();
      app.nav.say(minutes == null ? 'The sleep timer is off.' : 'Music stops in $minutes minutes.');
    }

    return WheelList(rows: [
      WheelRow('Off', glyph: app.player.sleepRemaining.value == null ? Glyph.check : null, onSelect: () => set(null)),
      for (final m in const [10, 20, 30, 45, 60, 90]) WheelRow('$m minutes', onSelect: () => set(m)),
    ]);
  }
}
