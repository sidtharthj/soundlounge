library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/models.dart';
import '../device/cassette.dart';
import '../device/device_nav.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../device/wheel_math.dart';
import 'app.dart';
import 'deck_view.dart';
import 'files.dart';
import 'search.dart';
import 'text_entry.dart';
import 'tracks.dart';

class MixtapesScreen extends StatelessWidget {
  const MixtapesScreen({super.key});

  static Future<void> _import(App app) async {
    Mixtape? made;
    await TextEntry.open(
      app,
      'Tape code',
      TextEntry(
        hint: 'Paste a tape code',
        help: 'A tape code is text someone copied from their own SoundLounge.',
        maxLength: 200000,
        lines: 4,
        done: 'Add tape',
        check: (code) async => made = await app.library.importShareCode(code),
      ),
    );
    if (made case final m?) {
      openTape(app, m.id);
      app.nav.say('${m.title} is now one of your tapes.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state, app.deck.motion]),
      builder: (_, _) {
        final tapes = app.library.mixtapes, inDeck = app.deck.loaded?.tape.id;
        return WheelList(
          // Someone with tapes most likely wants one of them.
          initial: tapes.isEmpty ? 0 : 1,
          header: tapes.isEmpty
              ? const MessagePanel(
                  glyph: Glyph.tape,
                  title: 'Make your first tape',
                  text: 'A tape is 60 or 90 minutes with two sides. When a side is full, it is full, so choose well.',
                )
              : null,
          rows: [
            WheelRow('New tape', glyph: Glyph.plus, chevron: true, onSelect: () => newTape(app)),
            for (final m in tapes)
              WheelRow(m.title,
                  swatch: tapeLabel(m.labelColor),
                  playing: m.id == inDeck,
                  sub: m.id == inDeck ? 'In the deck' : 'A ${left(m.left(TapeSide.a))} left, B ${left(m.left(TapeSide.b))} left',
                  detail: '${m.minutes}',
                  chevron: true,
                  semantics: '${m.title}, ${m.minutes} minute tape${m.id == inDeck ? ', in the deck' : ''}',
                  onSelect: () => openTape(app, m.id)),
            WheelRow('Add from a code', chevron: true, onSelect: () => _import(app)),
          ],
        );
      },
    );
  }
}

void openTape(App app, String id) {
  final m = app.library.mixtape(id);
  if (m != null) app.nav.push<void>(m.title, (_) => TapeScreen(id: id));
}

/// Makes a tape and, unless [open] is false, shows it. Completes with its id.
Future<String?> newTape(App app, {bool open = true}) async {
  final id = await app.nav.push<String>('New tape', (_) => const TapeEditor());
  if (id != null && open) openTape(app, id);
  return id;
}

/// Creates a tape, or changes the name, note and color of one.
class TapeEditor extends StatefulWidget {
  const TapeEditor({super.key, this.tape});
  final Mixtape? tape;
  @override
  State<TapeEditor> createState() => _TapeEditorState();
}

class _TapeEditorState extends State<TapeEditor> {
  late String _title = widget.tape?.title ?? '', _note = widget.tape?.note ?? '';
  late int _minutes = widget.tape?.minutes ?? 60, _label = widget.tape?.labelColor ?? 0;
  bool _busy = false;

  Future<void> _name(App app) async {
    final s = await TextEntry.open(
        app, 'Tape name', TextEntry(hint: 'Name of the tape', initial: _title, maxLength: 40));
    if (s != null && mounted) setState(() => _title = s);
  }

  Future<void> _save(App app) async {
    if (_busy) return;
    if (_title.isEmpty) {
      await _name(app);
      if (!mounted || _title.isEmpty) return;
    }
    _busy = true;
    String? id;
    final ok = await app.attempt(() async {
      final old = widget.tape;
      if (old == null) {
        id = (await app.library.createMixtape(title: _title, minutes: _minutes, labelColor: _label, note: _note)).id;
      } else {
        // Songs may have changed since this page opened, so start from the stored tape.
        final now = app.library.mixtape(old.id) ?? old;
        await app.library.saveMixtape(now.copyWith(title: _title, note: _note, labelColor: _label));
        id = old.id;
      }
    });
    _busy = false;
    if (ok && mounted) app.nav.pop(id);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), old = widget.tape;
    return WheelList(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Center(
          child: LayoutBuilder(
            builder: (_, box) => Cassette(
              title: _title.isEmpty ? 'Untitled' : _title,
              label: tapeLabel(_label),
              minutes: _minutes,
              wound: old == null ? 0 : tapeUsed(old, TapeSide.a),
              width: box.maxWidth >= wideRows - 28 ? 186 : (box.maxWidth * 0.62).clamp(150, 260),
            ),
          ),
        ),
      ),
      rows: [
        WheelRow('Name', detail: _title.isEmpty ? 'Not set' : _title, chevron: true, onSelect: () => _name(app)),
        if (old == null)
          WheelRow('Length', detail: '$_minutes min', onSelect: () => setState(() => _minutes = _minutes == 60 ? 90 : 60)),
        WheelRow('Color',
            swatch: tapeLabel(_label),
            detail: tapeLabels[_label.clamp(0, tapeLabels.length - 1)].$1,
            onSelect: () => setState(() => _label = (_label + 1) % tapeLabels.length)),
        WheelRow('Note', detail: _note.isEmpty ? 'None' : _note, chevron: true, onSelect: () async {
          final s = await TextEntry.open(app, 'Note',
              TextEntry(hint: 'Who is it for? When should it be played?', initial: _note, maxLength: 280, lines: 4, allowEmpty: true));
          if (s != null && mounted) setState(() => _note = s);
        }),
        WheelRow(old == null ? 'Make tape' : 'Save', glyph: Glyph.check, onSelect: () => _save(app)),
      ],
    );
  }
}

double tapeUsed(Mixtape m, TapeSide s) => m.used(s).inMilliseconds / m.sideLength.inMilliseconds;

class TapeScreen extends StatefulWidget {
  const TapeScreen({super.key, required this.id});
  final String id;
  @override
  State<TapeScreen> createState() => _TapeScreenState();
}

class _TapeScreenState extends State<TapeScreen> {
  final _list = GlobalKey<WheelListState>();
  TapeSide _side = TapeSide.a;

  /// While a song is picked up: the side as it would become, and where the song is.
  List<Track>? _draft;
  int _moving = -1;

  bool _turn(WheelTurn t) {
    final d = _draft;
    if (d == null) return false;
    final to = (_moving + t.detents).clamp(0, d.length - 1);
    if (to == _moving) return true;
    setState(() {
      d.insert(to, d.removeAt(_moving));
      _moving = to;
    });
    _list.currentState?.select(_lead + to);
    return true;
  }

  int _lead = 0;

  /// The side in the deck, which this page turns over along with.
  TapeSide? _followed;

  void _drop(App app, Mixtape m) {
    final d = _draft!;
    setState(() => _draft = null);
    app.attempt(() => app.library.saveMixtape(_side == TapeSide.a ? m.copyWith(sideA: d) : m.copyWith(sideB: d)));
  }

  void _pickUp(App app, Track t, int i, Mixtape m) {
    app.nav.pop();
    setState(() {
      _draft = [...m.side(_side)];
      _moving = i;
    });
    app.nav.say('Turn to move the song. Press to drop it.');
  }

  void _remove(App app, Track t) {
    app.nav.pop();
    final m = app.library.mixtape(widget.id);
    if (m == null) return;
    final rest = [...m.side(_side)]..remove(t);
    app.attempt(() => app.library.saveMixtape(_side == TapeSide.a ? m.copyWith(sideA: rest) : m.copyWith(sideB: rest)),
        done: 'Taken off the tape.');
  }

  Future<void> _delete(App app, Mixtape m) async {
    final yes = await app.nav.push<bool>(
        'Delete tape',
        (_) => WheelList(
              header: MessagePanel(
                  glyph: Glyph.warn, title: 'Delete ${m.title}?', text: 'The tape cannot be brought back. The songs themselves stay.'),
              back: false,
              rows: [
                WheelRow('Keep the tape', onSelect: () => app.nav.pop(false)),
                WheelRow('Delete the tape', onSelect: () => app.nav.pop(true)),
              ],
            ));
    if (yes != true) return;
    if (await app.attempt(() => app.library.deleteMixtape(m.id), done: 'Tape deleted.')) {
      if (mounted) app.nav.pop();
    }
  }

  Future<void> _edit(App app, Mixtape m) async {
    final page = PageScope.of(context).page;
    await app.nav.push<String>('Edit tape', (_) => TapeEditor(tape: m));
    final now = app.library.mixtape(m.id);
    if (mounted && now != null) page.title.value = now.title;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state, app.deck.motion]),
      builder: (context, _) {
        final m = app.library.mixtape(widget.id), deck = app.deck.loaded;
        final inDeck = deck?.tape.id == widget.id ? deck!.side : null;
        if (inDeck != _followed && _draft == null) {
          _followed = inDeck;
          _side = inDeck ?? _side;
        }
        if (m == null) {
          return WheelList(
            header: const MessagePanel(glyph: Glyph.tape, title: 'This tape is gone', text: 'It was deleted.'),
            rows: const [],
          );
        }
        final songs = _draft ?? m.side(_side), name = sideName(_side);
        final here = inDeck == _side;
        final playable = songs.isNotEmpty && _draft == null;
        _lead = songs.isEmpty ? 0 : 2;
        final turnOver = WheelRow('Look at side ${sideName(otherSide(_side))}', onSelect: () {
          setState(() => _side = otherSide(_side));
          _list.currentState?.select(0);
        });
        return WheelList(
          key: _list,
          back: _draft == null,
          onTurn: _turn,
          onMenu: () {
            if (_draft == null) return false;
            setState(() => _draft = null);
            return true;
          },
          header: _heading(app, skin, m, here),
          rows: [
            if (songs.isNotEmpty) ...[
              if (here && playable)
                for (final a in deckActions(app)) WheelRow(a.label, glyph: a.glyph, detail: a.detail, onSelect: a.act)
              else ...[
                WheelRow('Play side $name', glyph: Glyph.play, onSelect: playable ? () => app.playTape(m, _side) : () => _drop(app, m)),
                turnOver,
              ],
            ],
            for (var i = 0; i < songs.length; i++)
              if (_draft != null)
                WheelRow(songs[i].title,
                    sub: songs[i].artist,
                    detail: clock(songs[i].duration),
                    glyph: i == _moving ? Glyph.move : null,
                    onSelect: () => _drop(app, m))
              else
                () {
                  final t = songs[i];
                  final row = trackRow(app, t,
                      onSelect: () => app.playTape(m, _side, i),
                      extra: [
                        if (songs.length > 1) WheelRow('Move on the tape', glyph: Glyph.move, onSelect: () => _pickUp(app, t, i, m)),
                        WheelRow('Take off the tape', onSelect: () => _remove(app, t)),
                      ]);
                  return WheelRow(row.label,
                      sub: row.sub,
                      detail: row.detail,
                      playing: here && row.playing,
                      onSelect: row.onSelect,
                      onMore: row.onMore);
                }(),
            WheelRow('Add songs',
                glyph: Glyph.plus,
                chevron: true,
                onSelect: () => app.nav.push<void>('Add to side $name', (_) => AddSongs(target: TapeTarget(m.id, _side)))),
            if (songs.isEmpty || here && playable) turnOver,
            WheelRow('Edit tape', chevron: true, onSelect: () => _edit(app, m)),
            WheelRow('Copy tape code',
                onSelect: () => app.attempt(() => app.system.copy(app.library.shareCode(m)),
                    done: [...m.sideA, ...m.sideB].any((t) => t.source == 'file')
                        ? 'Copied, without the songs from your own files.'
                        : 'Copied. Send it to someone with SoundLounge.')),
            WheelRow('Delete tape', chevron: true, onSelect: () => _delete(app, m)),
          ],
        );
      },
    );
  }

  Widget _heading(App app, Skin skin, Mixtape m, bool here) {
    final songs = _draft ?? m.side(_side), s = app.player.state.value, moving = app.deck.motion.value != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: LayoutBuilder(
        builder: (_, box) => ValueListenableBuilder(
          valueListenable: app.player.position,
          builder: (_, _, _) {
            final head = here ? (moving ? 0.0 : app.deck.wound) : null;
            // Side by side where the screen is wide and low, so that the songs stay in view.
            final wide = box.maxWidth >= wideRows - 28;
            final cassette = LoadedCassette(
              app: app,
              tape: m,
              side: _side,
              width: wide ? 230 : (box.maxWidth * 0.68).clamp(150, 280),
              wound: head ?? tapeUsed(m, _side),
            );
            final facts = [
              TapeStrip(
                songs: [for (final t in songs) t.duration],
                total: m.sideLength,
                playing: here && !moving && s.current != null ? songs.indexOf(s.current!) : -1,
                head: head,
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: Text(here ? deckLine(app) : 'Side ${sideName(_side)}, ${songs.isEmpty ? 'blank' : count(songs.length, 'song')}',
                      style: pixelText(skin.ink, 18), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                Text('${clock(m.left(_side))} left', style: pixelText(skin.ink, 18)),
              ]),
              if (m.note.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(m.note, style: readingText(skin.ink, size: 15.5))),
            ];
            return wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    cassette,
                    const SizedBox(width: 22),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: facts),
                      ),
                    ),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Center(child: cassette),
                    const SizedBox(height: 14),
                    ...facts,
                  ]);
          },
        ),
      ),
    );
  }
}

/// Where to look for songs to put on a tape.
class AddSongs extends StatelessWidget {
  const AddSongs({super.key, required this.target});
  final TapeTarget target;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context);
    void open(String title, Widget page) => app.nav.push<void>(title, (_) => page);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final m = app.library.mixtape(target.tapeId);
        return WheelList(
          header: m == null
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Text('${clock(m.left(target.side))} left on side ${sideName(target.side)} of ${m.title}. Each song you select goes straight on.',
                      style: readingText(skin.ink, size: 15.5)),
                ),
          rows: [
            WheelRow('Search', chevron: true, onSelect: () => open('Search', SearchScreen(target: target))),
            WheelRow('Liked songs', chevron: true, onSelect: () => open('Liked songs', LikedScreen(target: target))),
            WheelRow('Recent', chevron: true, onSelect: () => open('Recent', RecentScreen(target: target))),
            WheelRow('My files', chevron: true, onSelect: () => open('My files', FilesScreen(target: target))),
          ],
        );
      },
    );
  }
}

/// Choosing a tape and side for one song.
class PickTape extends StatelessWidget {
  const PickTape({super.key, required this.track});
  final Track track;

  void _pick(App app, String id) => app.nav.push<void>('Which side?', (_) => PickSide(track: track, tapeId: id));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final tapes = app.library.mixtapes;
        return WheelList(
          header: tapes.isEmpty
              ? const MessagePanel(glyph: Glyph.tape, title: 'No tapes yet', text: 'Make one and this song goes on it.')
              : null,
          rows: [
            for (final m in tapes)
              WheelRow(m.title,
                  swatch: tapeLabel(m.labelColor),
                  sub: 'A ${left(m.left(TapeSide.a))} left, B ${left(m.left(TapeSide.b))} left',
                  chevron: true,
                  onSelect: () => _pick(app, m.id)),
            WheelRow('New tape', glyph: Glyph.plus, chevron: true, onSelect: () async {
              final id = await newTape(app, open: false);
              if (id != null) _pick(app, id);
            }),
          ],
        );
      },
    );
  }
}

class PickSide extends StatelessWidget {
  const PickSide({super.key, required this.track, required this.tapeId});
  final Track track;
  final String tapeId;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(listenable: app.library, builder: (_, _) => _sides(app));
  }

  Widget _sides(App app) {
    final m = app.library.mixtape(tapeId);
    if (m == null) return const WheelList(rows: []);
    return WheelList(
      header: track.duration > Duration.zero
          ? SongHeading(track)
          : const MessagePanel(
              glyph: Glyph.tape,
              title: 'Play it once first',
              text: 'The length of your own files is only known after they have been played. Then this song can go on a tape.',
            ),
      initial: tapeProblem(m, TapeSide.a, track) == null ? 0 : 1,
      rows: [
        for (final s in TapeSide.values)
          WheelRow('Side ${sideName(s)}',
              sub: m.side(s).contains(track)
                  ? 'Already on this side'
                  : m.fits(track, s) || track.duration <= Duration.zero
                      ? '${clock(m.left(s))} left'
                      : 'Too long by ${clock(track.duration - m.left(s))}', onSelect: () => app.addToTape(TapeTarget(m.id, s), track)),
      ],
    );
  }
}
