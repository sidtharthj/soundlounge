library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/models.dart';
import '../device/cassette.dart';
import '../device/device_nav.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../device/wheel_math.dart';
import 'app.dart';
import 'bring.dart';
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
      'Mixtape code',
      TextEntry(
        hint: 'Paste a mixtape code',
        help: 'A mixtape code is text that someone copied from their own PhonL.',
        maxLength: 200000,
        lines: 4,
        done: 'Add mixtape',
        check: (code) async => made = await app.library.importShareCode(code),
      ),
    );
    if (made case final m?) {
      openTape(app, m.id);
      app.nav.say('${m.title} is now one of your mixtapes.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state, app.deck.motion, app.bringing]),
      builder: (_, _) {
        final tapes = app.library.mixtapes, inDeck = app.deck.loaded?.tape.id;
        return WheelList(
          // Someone with mixtapes most likely wants one of them.
          initial: tapes.isEmpty ? 0 : 1,
          header: tapes.isEmpty
              ? const MessagePanel(
                  glyph: Glyph.tape,
                  title: 'Make your first mixtape',
                  text: 'A mixtape is a playlist with two sides, like a cassette. Put as many songs on it as you like.',
                )
              : null,
          rows: [
            WheelRow('New mixtape', glyph: Glyph.plus, chevron: true, onSelect: () async {
              final id = await newMixtape(app);
              if (id != null) openTape(app, id);
            }),
            for (final m in tapes)
              WheelRow(m.title,
                  swatch: tapeLabel(m.labelColor),
                  playing: m.id == inDeck,
                  sub: size(m.songs),
                  chevron: true,
                  semantics: '${m.title}, ${size(m.songs)}${m.id == inDeck ? ', in the deck' : ''}',
                  onSelect: () => openTape(app, m.id)),
            WheelRow('Bring in a playlist',
                sub: app.bringing.value?.list.title ?? 'From YouTube, Spotify or a file',
                chevron: true,
                onSelect: () => openBring(app)),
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

const _maxName = 60;

/// Asks for a name and makes the mixtape. Completes with its id, or with null when cancelled.
Future<String?> newMixtape(App app, {List<Track> songs = const [], String name = ''}) async {
  Mixtape? made;
  await TextEntry.open(
    app,
    'New mixtape',
    TextEntry(
      hint: 'Name of the mixtape',
      help: songs.length < 2 ? null : 'A mixtape is a playlist with two sides. These songs go over both, in the same order.',
      initial: name.characters.take(_maxName).toString(),
      maxLength: _maxName,
      done: songs.length < 2 ? 'Make mixtape' : 'Save mixtape',
      check: (name) async =>
          made = await app.library.createMixtape(title: name, labelColor: freshLabel(app.library.mixtapes), songs: songs),
    ),
  );
  return made?.id;
}

/// The label color used least so far, so that mixtapes can be told apart without anyone choosing.
int freshLabel(List<Mixtape> tapes) {
  final used = List.filled(tapeLabels.length, 0);
  for (final m in tapes) {
    used[m.labelColor.clamp(0, used.length - 1)]++;
  }
  return used.indexOf(used.reduce(math.min));
}

/// Keeps a list of songs that came from somewhere else, such as the queue or a YouTube playlist.
Future<void> saveAsMixtape(App app, List<Track> songs, String? from) async {
  final label = from ?? '', name = readSideLabel(label)?.title ?? label.replaceFirst('Search: ', '');
  final id = await newMixtape(app, songs: songs, name: name);
  if (id != null) app.nav.say('Saved. It is under Mixtapes.');
}

/// Where a song goes when nobody says which side: to the end, as on any playlist.
TapeSide endOf(Mixtape m) => m.sideB.isEmpty ? TapeSide.a : TapeSide.b;

/// Puts [t] on a mixtape it is not on yet. The same song on both sides takes [PickSide].
Future<void> putOnTape(App app, TapeTarget to, Track t) async {
  if (app.library.mixtape(to.tapeId) case final m?) {
    for (final s in TapeSide.values) {
      if (m.side(s).contains(t)) return app.nav.say('It is already on side ${sideName(s)} of ${m.title}.');
    }
  }
  await app.addToTape(to, t);
}

/// The songs that need no adding any more. Empty when none are being added.
Set<Track> alreadyOn(App app, TapeTarget? to) => {...?(to == null ? null : app.library.mixtape(to.tapeId)?.songs)};

/// The name, color and note of a mixtape. Each is kept as soon as it is chosen.
class TapeEditor extends StatelessWidget {
  const TapeEditor({super.key, required this.id});
  final String id;

  /// Songs may have changed since this page opened, so this starts from the stored mixtape.
  static Future<void> _save(App app, String id, Mixtape Function(Mixtape m) change) async {
    final now = app.library.mixtape(id);
    if (now == null) throw const AppFailure(FailureKind.storage, 'That mixtape no longer exists.');
    await app.library.saveMixtape(change(now));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final m = app.library.mixtape(id);
        if (m == null) return const _Gone();
        final color = m.labelColor.clamp(0, tapeLabels.length - 1);
        return WheelList(
          header: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Center(
              child: LayoutBuilder(
                builder: (_, box) => Cassette(
                  title: m.title,
                  label: tapeLabel(color),
                  wound: 0,
                  width: box.maxWidth >= wideRows - 28 ? 186 : (box.maxWidth * 0.62).clamp(150, 260),
                ),
              ),
            ),
          ),
          rows: [
            WheelRow('Name',
                detail: m.title,
                chevron: true,
                onSelect: () => TextEntry.open(
                    app,
                    'Name',
                    TextEntry(
                        hint: 'Name of the mixtape',
                        initial: m.title,
                        maxLength: math.max(_maxName, m.title.characters.length),
                        done: 'Save',
                        check: (s) => _save(app, id, (m) => m.copyWith(title: s))))),
            WheelRow('Color',
                swatch: tapeLabel(color),
                detail: tapeLabels[color].$1,
                onSelect: () =>
                    app.attempt(() => _save(app, id, (m) => m.copyWith(labelColor: (color + 1) % tapeLabels.length)))),
            WheelRow('Note',
                detail: m.note.isEmpty ? 'None' : m.note,
                chevron: true,
                onSelect: () => TextEntry.open(
                    app,
                    'Note',
                    TextEntry(
                        hint: 'Who is it for? When should it be played?',
                        initial: m.note,
                        maxLength: math.max(280, m.note.characters.length),
                        lines: 4,
                        done: 'Save',
                        allowEmpty: true,
                        check: (s) => _save(app, id, (m) => m.copyWith(note: s))))),
          ],
        );
      },
    );
  }
}

class _Gone extends StatelessWidget {
  const _Gone();
  @override
  Widget build(BuildContext context) => const WheelList(
        header: MessagePanel(glyph: Glyph.tape, title: 'This mixtape is gone', text: 'It was deleted.'),
        rows: [],
      );
}

/// A mixtape as one list: side A, side B and everything on them.
class TapeScreen extends StatefulWidget {
  const TapeScreen({super.key, required this.id});
  final String id;
  @override
  State<TapeScreen> createState() => _TapeScreenState();
}

class _TapeScreenState extends State<TapeScreen> {
  final _list = GlobalKey<WheelListState>();

  /// Play, Shuffle and the heading of side A.
  static const _lead = 3;

  /// Both sides in one list, as the rows show them. Null stands for the heading of side B.
  static List<Track?> _line(Mixtape m) => [...m.sideA, null, ...m.sideB];

  /// While a song is picked up: the mixtape as it would become, where the song is, and where it was.
  List<Track?>? _draft;
  int _moving = -1, _from = -1, _middleBefore = -1;

  bool _turn(WheelTurn t) {
    final d = _draft;
    if (d == null) return false;
    var to = (_moving + t.detents).clamp(0, d.length - 1);
    final song = d[_moving]!, middle = d.indexOf(null), onA = _moving < middle;
    final nav = AppScope.of(context).nav, stays = (onA ? to >= middle : to <= middle) && d.where((x) => x == song).length > 1;
    if (stays) {
      to = onA ? middle - 1 : middle + 1;
      nav.say('It is on side ${onA ? 'B' : 'A'} as well, so it stays on this one.');
    }
    if (to == _moving) return true;
    setState(() {
      d.insert(to, d.removeAt(_moving));
      _moving = to;
    });
    // The hint lies over the last row, where the song may be by now.
    if (!stays) nav.hush();
    _list.currentState?.select(_lead + to);
    return true;
  }

  void _pickUp(App app, TapeSide side, Track t) {
    app.nav.pop();
    final m = app.library.mixtape(widget.id), at = m?.side(side).indexOf(t) ?? -1;
    if (at < 0) return;
    setState(() {
      _draft = _line(m!);
      _middleBefore = m.sideA.length;
      _moving = _from = side == TapeSide.a ? at : m.sideA.length + 1 + at;
    });
    _list.currentState?.select(_lead + _moving);
    app.nav.say('Turn to move the song. Press to drop it.');
  }

  void _drop(App app) {
    final d = _draft!, middle = d.indexOf(null);
    setState(() => _draft = null);
    if (_moving == _from) return;
    final song = d[_moving]!, from = _from < _middleBefore ? TapeSide.a : TapeSide.b, to = _moving < middle ? TapeSide.a : TapeSide.b;
    // Those above it on its new side, the nearest first.
    final above = d.sublist(to == TapeSide.a ? 0 : middle + 1, _moving).reversed;
    // The move alone, as another device may have put songs on the mixtape or taken some off meanwhile.
    _change(app, (m) {
      if (!m.side(from).contains(song) || from != to && m.side(to).contains(song)) return m;
      final without = m.withSide(from, [...m.side(from)]..remove(song)), songs = [...without.side(to)];
      final next = above.where(songs.contains).firstOrNull;
      return without.withSide(to, songs..insert(next == null ? 0 : songs.indexOf(next) + 1, song));
    });
  }

  bool _putBack() {
    if (_draft == null) return false;
    setState(() => _draft = null);
    _list.currentState?.select(_lead + _from);
    return true;
  }

  /// Changes the mixtape as it is now; it may have changed while the options were open.
  Future<bool> _change(App app, Mixtape Function(Mixtape m) change, [String? done]) =>
      app.attempt(() => TapeEditor._save(app, widget.id, change), done: done);

  void _toOther(App app, TapeSide side, Track t) {
    app.nav.pop();
    final to = otherSide(side);
    _change(
        app,
        (m) => m.withSide(side, [...m.side(side)]..remove(t)).withSide(to, [
              ...m.side(to),
              if (!m.side(to).contains(t)) t,
            ]),
        'Now on side ${sideName(to)}.');
  }

  void _takeOff(App app, TapeSide side, Track t, Mixtape m) {
    app.nav.pop();
    _change(app, (m) => m.withSide(side, [...m.side(side)]..remove(t)), 'Taken off ${m.title}.');
  }

  /// Worth offering when a side is blank or far shorter. Not with a song on both sides, which would lose one.
  static bool _lopsided(Mixtape m) {
    final songs = m.songs;
    if (songs.length < 2 || songs.toSet().length < songs.length) return false;
    final off = (Mixtape.halves(songs).a.length - m.sideA.length).abs();
    return off > 0 && (m.sideA.isEmpty || m.sideB.isEmpty || off > songs.length / 5);
  }

  void _evenOut(App app) => _change(app, (m) {
        final (:a, :b) = Mixtape.halves(m.songs);
        return m.copyWith(sideA: a, sideB: b);
      }, 'Both sides are about as long now.');

  void _add(App app, Mixtape m, [TapeSide? side]) =>
      app.nav.push<void>('Add songs', (_) => AddSongs(target: TapeTarget(m.id, side ?? endOf(m))));

  Future<void> _delete(App app, Mixtape m) async {
    final yes = await app.nav.push<bool>(
        'Delete mixtape',
        (_) => WheelList(
              header: MessagePanel(
                  glyph: Glyph.warn,
                  title: 'Delete ${m.title}?',
                  text: 'The mixtape cannot be brought back. The songs themselves stay.'),
              back: false,
              rows: [
                WheelRow('Keep the mixtape', onSelect: () => app.nav.pop(false)),
                WheelRow('Delete the mixtape', onSelect: () => app.nav.pop(true)),
              ],
            ));
    if (yes != true) return;
    if (await app.attempt(() => app.library.deleteMixtape(m.id), done: 'Mixtape deleted.')) {
      if (mounted) app.nav.pop();
    }
  }

  Future<void> _edit(App app) async {
    final page = PageScope.of(context).page;
    await app.nav.push<void>('Edit mixtape', (_) => TapeEditor(id: widget.id));
    final now = app.library.mixtape(widget.id);
    if (mounted && now != null) page.title.value = now.title;
  }

  /// The heading of a side does what makes sense for it: play it, rewind or swap it in the deck, or fill it.
  WheelRow _heading(App app, Mixtape m, TapeSide s, TapeSide? inDeck, {required bool moving}) {
    final name = 'Side ${sideName(s)}', long = size(m.side(s), none: 'Blank');
    final (does, act) = switch (s) {
      _ when moving => (null, () => _drop(app)),
      _ when m.side(s).isEmpty => ('Add songs', () => _add(app, m, s)),
      _ when inDeck == null => ('Play', () => app.playTape(m, s)),
      _ when inDeck == s => ('Rewind', () => unawaited(app.deck.rewind())),
      _ => ('Swap', app.deck.swap),
    };
    return WheelRow(name,
        glyph: Glyph.tape, sub: long, detail: does, semantics: '$name, $long${does == null ? '' : '. $does'}', onSelect: act);
  }

  WheelRow _song(App app, Mixtape m, TapeSide s, int i, {required bool here, required Set<Track> across}) {
    final t = m.side(s)[i], other = otherSide(s);
    final row = trackRow(app, t, onSelect: () => app.playTape(m, s, i), extra: [
      if (m.side(s).length + across.length > 1) WheelRow('Move', glyph: Glyph.move, onSelect: () => _pickUp(app, s, t)),
      if (!across.contains(t)) WheelRow('Move to side ${sideName(other)}', onSelect: () => _toOther(app, s, t)),
      WheelRow('Take off this mixtape', onSelect: () => _takeOff(app, s, t, m)),
    ]);
    return WheelRow(row.label,
        sub: row.sub, detail: row.detail, playing: here && row.playing, onSelect: row.onSelect, onMore: row.onMore);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state, app.deck.motion]),
      builder: (context, _) {
        final m = app.library.mixtape(widget.id), deck = app.deck.loaded;
        if (m == null) return const _Gone();
        final inDeck = deck?.tape.id == widget.id ? deck!.side : null, draft = _draft;
        final top = _Top(app: app, tape: m, inDeck: inDeck);
        if (m.isEmpty) {
          return WheelList(
            key: _list,
            header: top,
            rows: [
              WheelRow('Add songs', glyph: Glyph.plus, chevron: true, onSelect: () => _add(app, m)),
              WheelRow('Edit mixtape', chevron: true, onSelect: () => _edit(app)),
              WheelRow('Delete mixtape', chevron: true, onSelect: () => _delete(app, m)),
            ],
          );
        }
        final first = m.sideA.isEmpty ? TapeSide.b : TapeSide.a;
        // While a song is picked up, any press drops it.
        void Function() or(void Function() act) => draft == null ? act : () => _drop(app);
        final middle = draft?.indexOf(null) ?? 0;
        final shown = draft == null
            ? m
            : m.copyWith(sideA: draft.sublist(0, middle).cast(), sideB: draft.sublist(middle + 1).cast());
        List<WheelRow> side(TapeSide s) {
          final across = m.side(otherSide(s)).toSet();
          return [
            _heading(app, shown, s, inDeck, moving: draft != null),
            if (draft == null)
              for (var i = 0; i < m.side(s).length; i++) _song(app, m, s, i, here: inDeck == s, across: across)
            else
              for (final (i, t) in shown.side(s).indexed)
                WheelRow(t.title,
                    sub: t.artist,
                    detail: t.duration > Duration.zero ? clock(t.duration) : null,
                    glyph: (s == TapeSide.a ? i : middle + 1 + i) == _moving ? Glyph.move : null,
                    onSelect: () => _drop(app)),
          ];
        }

        return WheelList(
          key: _list,
          back: draft == null,
          onTurn: _turn,
          onMenu: _putBack,
          header: top,
          rows: [
            WheelRow('Play', glyph: Glyph.play, onSelect: or(() => app.playTape(m, first))),
            WheelRow('Shuffle', glyph: Glyph.shuffle, onSelect: or(() => app.shuffleTape(m))),
            ...side(TapeSide.a),
            ...side(TapeSide.b),
            if (draft == null) ...[
              WheelRow('Add songs', glyph: Glyph.plus, chevron: true, onSelect: () => _add(app, m)),
              if (_lopsided(m)) WheelRow('Even out the sides', glyph: Glyph.swap, onSelect: () => _evenOut(app)),
              WheelRow('Edit mixtape', chevron: true, onSelect: () => _edit(app)),
              WheelRow('Copy mixtape code',
                  onSelect: () => app.attempt(() => app.system.copy(app.library.shareCode(m)),
                      done: m.songs.any((t) => t.isFile)
                          ? 'Copied, without the songs from your own files.'
                          : 'Copied. Send it to someone with PhonL.')),
              WheelRow('Delete mixtape', chevron: true, onSelect: () => _delete(app, m)),
            ],
          ],
        );
      },
    );
  }
}

/// The cassette, which goes along with the deck, and what is on it.
class _Top extends StatelessWidget {
  const _Top({required this.app, required this.tape, required this.inDeck});
  final App app;
  final Mixtape tape;
  final TapeSide? inDeck;

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), m = tape, on = inDeck;
    final side = on ?? (m.sideA.isEmpty && !m.isEmpty ? TapeSide.b : TapeSide.a);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: LayoutBuilder(
        builder: (_, box) => ValueListenableBuilder(
          valueListenable: app.player.position,
          builder: (_, _, _) {
            final wide = box.maxWidth >= wideRows - 28;
            // Beside its facts, so that the songs stay in view.
            final cassette = LoadedCassette(
              app: app,
              tape: m,
              side: side,
              width: wide ? 186 : (box.maxWidth * 0.42).clamp(92, 186),
              wound: on == null || app.deck.motion.value != null ? 0 : app.deck.wound,
            );
            final line = pixelText(skin.ink, 18), reading = readingText(skin.ink, size: 15.5);
            final what = Text(on == null ? size(m.songs) : deckLine(app), style: line, maxLines: wide ? 1 : 2, overflow: TextOverflow.ellipsis);
            final time = on != null && m.length(on) > Duration.zero ? Text(clock(m.length(on)), style: line) : null;
            final words = [
              if (m.note.isNotEmpty) Text(m.note, style: reading),
              if (m.isEmpty) Text('Add songs here, or find one anywhere. $optionsHint on it and choose Add to a mixtape.', style: reading),
            ];
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
                cassette,
                SizedBox(width: wide ? 22 : 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (wide) const SizedBox(height: 12),
                    if (m.isEmpty)
                      Text('Ready for songs', style: pixelText(skin.ink, 24, weight: 600))
                    else ...[
                      on == null ? TapeStrip(songs: [for (final t in m.songs) t.duration]) : TapeProgress(app: app),
                      const SizedBox(height: 8),
                      if (wide) Row(children: [Expanded(child: what), ?time]) else ...[what, ?time],
                    ],
                    if (wide) for (final w in words) Padding(padding: const EdgeInsets.only(top: 8), child: w),
                  ]),
                ),
              ]),
              if (!wide) for (final w in words) Padding(padding: const EdgeInsets.only(top: 10), child: w),
            ]);
          },
        ),
      ),
    );
  }
}

/// Where to look for songs to put on a mixtape. They go to its end; another side is one press away.
class AddSongs extends StatefulWidget {
  const AddSongs({super.key, required this.target});
  final TapeTarget target;
  @override
  State<AddSongs> createState() => _AddSongsState();
}

class _AddSongsState extends State<AddSongs> {
  late TapeTarget _to = widget.target;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context), to = _to;
    void open(String title, Widget page) => app.nav.push<void>(title, (_) => page);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final m = app.library.mixtape(to.tapeId);
        if (m == null) return const _Gone();
        return WheelList(
          header: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Text('Find a song and press it. It goes straight on ${m.title}.', style: readingText(skin.ink, size: 15.5)),
          ),
          rows: [
            WheelRow('Search', chevron: true, onSelect: () => open('Search', SearchScreen(target: to))),
            WheelRow('Liked songs', chevron: true, onSelect: () => open('Liked songs', LikedScreen(target: to))),
            WheelRow('Recent', chevron: true, onSelect: () => open('Recent', RecentScreen(target: to))),
            WheelRow('My files', chevron: true, onSelect: () => open('My files', FilesScreen(target: to))),
            WheelRow('Put them on',
                glyph: Glyph.swap,
                detail: 'Side ${sideName(to.side)}',
                onSelect: () => setState(() => _to = TapeTarget(to.tapeId, otherSide(to.side)))),
          ],
        );
      },
    );
  }
}

/// Choosing a mixtape for one song. One press adds it to the end; holding asks for the side.
class PickTape extends StatelessWidget {
  const PickTape({super.key, required this.track});
  final Track track;

  Future<void> _new(App app) async {
    final id = await newMixtape(app, songs: [track]);
    if (id != null) app.nav.say('Added to side A of ${app.library.mixtape(id)?.title}.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final tapes = app.library.mixtapes;
        return WheelList(
          initial: tapes.isEmpty ? 0 : 1,
          header: tapes.isEmpty
              ? const MessagePanel(
                  glyph: Glyph.tape,
                  title: 'No mixtapes yet',
                  text: 'A mixtape is a playlist with two sides. Make one and this song goes on it.')
              : SongHeading(track),
          rows: [
            WheelRow('New mixtape', glyph: Glyph.plus, chevron: true, onSelect: () => _new(app)),
            for (final m in tapes)
              () {
                final has = m.sideA.contains(track) || m.sideB.contains(track);
                return WheelRow(m.title,
                    swatch: tapeLabel(m.labelColor),
                    glyph: has ? Glyph.check : null,
                    sub: size(m.songs),
                    semantics: '${m.title}, ${size(m.songs)}${has ? ', this song is on it' : ''}',
                    onSelect: () => putOnTape(app, TapeTarget(m.id, endOf(m)), track),
                    onMore: () => app.nav.push<void>('Which side?', (_) => PickSide(track: track, tapeId: m.id)));
              }(),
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
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final m = app.library.mixtape(tapeId);
        if (m == null) return const _Gone();
        return WheelList(
          header: SongHeading(track),
          initial: m.sideA.contains(track) ? 1 : 0,
          rows: [
            for (final s in TapeSide.values)
              WheelRow('Side ${sideName(s)}',
                  glyph: m.side(s).contains(track) ? Glyph.check : null,
                  sub: size(m.side(s), none: 'Blank'),
                  onSelect: () => app.addToTape(TapeTarget(m.id, s), track)),
          ],
        );
      },
    );
  }
}
