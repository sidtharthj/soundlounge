/// Lists of songs, and what can be done with one.
library;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import 'app.dart';
import 'mixtapes.dart';

/// One song as a row. [onSelect] is the centre button; holding it opens the song's options.
WheelRow trackRow(App app, Track t, {required VoidCallback onSelect, List<WheelRow> extra = const [], String? detail, Glyph? glyph}) {
  final playing = app.player.state.value.current == t;
  return WheelRow(
    t.title,
    sub: t.artist,
    detail: detail ?? (t.duration > Duration.zero ? clock(t.duration) : null),
    glyph: glyph,
    playing: playing,
    onSelect: onSelect,
    onMore: () => openSongOptions(app, t, extra: extra),
  );
}

void openSongOptions(App app, Track t, {List<WheelRow> extra = const []}) =>
    app.nav.push<void>('Song options', (_) => SongOptions(track: t, extra: extra));

class SongOptions extends StatelessWidget {
  const SongOptions({super.key, required this.track, this.extra = const []});
  final Track track;

  /// Options that only make sense where the song was opened from, such as taking it off a mixtape.
  final List<WheelRow> extra;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) => WheelList(
        header: SongHeading(track),
        rows: [
          WheelRow('Play next', onSelect: () => app.enqueue(track, next: true)),
          WheelRow('Add to queue', onSelect: () => app.enqueue(track, next: false)),
          ...songActions(app, track),
          ...extra,
        ],
      ),
    );
  }
}

class SongHeading extends StatelessWidget {
  const SongHeading(this.track, {super.key});
  final Track track;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(track.title, style: pixelText(skin.ink, 23, weight: 600), maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(track.artist, style: readingText(skin.ink, size: 15.5), maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    );
  }
}

/// The options that apply to a song wherever it is.
List<WheelRow> songActions(App app, Track t) {
  final credit = WheelRow(t.isFile ? 'File details' : 'Credit and link',
      chevron: true,
      onSelect: () => app.nav.push<void>(t.isFile ? 'File details' : 'Credit', (_) => CreditScreen(track: t)));
  return [
    WheelRow(app.library.isLiked(t.id) ? 'Unlike' : 'Like',
        glyph: app.library.isLiked(t.id) ? Glyph.heart : null, onSelect: () => app.like(t)),
    WheelRow('Add to a mixtape', chevron: true, onSelect: () => app.nav.push<void>('Add to a mixtape', (_) => PickTape(track: t))),
    if (t.isYouTube)
      WheelRow('Similar songs',
          chevron: true,
          onSelect: () => app.nav.push<void>(
              'Similar songs',
              (_) => LoadedTracks(
                    load: () async => (title: 'Similar to ${t.title}', tracks: await app.music.related(t)),
                    waiting: 'Asking YouTube for songs like this one.',
                    empty: 'YouTube has no suggestions for this song.',
                  ))),
    credit,
  ];
}

class CreditScreen extends StatelessWidget {
  const CreditScreen({super.key, required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context);
    final isFile = track.isFile;
    final link = track.link;
    final uri = link == null || isFile ? null : Uri.tryParse(link);
    final web = uri != null && (uri.scheme == 'https' || uri.scheme == 'http');
    Widget line(String what, String value) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(what, style: pixelText(skin.soft, 16)),
            Text(value, style: readingText(skin.ink, size: 16)),
          ]),
        );
    return WheelList(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          line('Title', track.title),
          line('Artist', track.artist),
          if (track.album case final a?) line('Album', a),
          if (!isFile) line('From', 'YouTube'),
          if (link != null) line(isFile ? 'File' : 'Page', link),
        ]),
      ),
      rows: [
        if (web)
          WheelRow('Open page', onSelect: () async {
            if (!await app.system.openLink(uri)) app.nav.say('No browser could open the page. Copy the link instead.');
          }),
        if (link != null)
          WheelRow(isFile ? 'Copy file path' : 'Copy link',
              onSelect: () => app.attempt(() => app.system.copy(link), done: 'Copied.')),
      ],
    );
  }
}

/// Songs that come from the library and change with it.
class LibraryTracks extends StatelessWidget {
  const LibraryTracks({
    super.key,
    required this.tracks,
    required this.label,
    required this.emptyGlyph,
    required this.emptyTitle,
    required this.emptyText,
    this.lead = const [],
    this.extra,
    this.target,
  });
  final List<Track> Function(Library lib) tracks;
  final String label;
  final Glyph emptyGlyph;
  final String emptyTitle, emptyText;

  /// Rows above the songs, kept when there are none.
  final List<WheelRow> lead;
  final List<WheelRow> Function(Track t)? extra;

  /// Selecting a song adds it here instead of playing it.
  final TapeTarget? target;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state]),
      builder: (_, _) {
        final list = tracks(app.library);
        final to = target, on = alreadyOn(app, to);
        return WheelList(
          header: list.isEmpty ? MessagePanel(glyph: emptyGlyph, title: emptyTitle, text: emptyText) : null,
          rows: [
            if (to == null) ...lead,
            if (list.isEmpty && lead.isEmpty) WheelRow('Search for music', chevron: true, onSelect: app.openSearch),
            for (var i = 0; i < list.length; i++)
              trackRow(
                app,
                list[i],
                onSelect: to == null ? () => app.play(list, i, label: label) : () => putOnTape(app, to, list[i]),
                glyph: on.contains(list[i]) ? Glyph.check : null,
                extra: extra?.call(list[i]) ?? const [],
              ),
          ],
        );
      },
    );
  }
}

class LikedScreen extends StatelessWidget {
  const LikedScreen({super.key, this.target});
  final TapeTarget? target;
  @override
  Widget build(BuildContext context) => LibraryTracks(
        tracks: (l) => l.liked,
        label: 'Liked songs',
        target: target,
        emptyGlyph: Glyph.heartOff,
        emptyTitle: 'No liked songs yet',
        emptyText: 'Like a song while it plays and it is kept here, on this device.',
      );
}

class RecentScreen extends StatelessWidget {
  const RecentScreen({super.key, this.target});
  final TapeTarget? target;
  @override
  Widget build(BuildContext context) => LibraryTracks(
        tracks: (l) => l.recent,
        label: 'Recent',
        target: target,
        emptyGlyph: Glyph.play,
        emptyTitle: 'Nothing played yet',
        emptyText: 'The last 200 songs you play are listed here.',
      );
}

/// Songs that have to be fetched: similar songs, or the contents of a link.
class LoadedTracks extends StatefulWidget {
  const LoadedTracks({super.key, required this.load, required this.waiting, required this.empty, this.target});
  final Future<({String title, List<Track> tracks})> Function() load;
  final String waiting, empty;
  final TapeTarget? target;
  @override
  State<LoadedTracks> createState() => _LoadedTracksState();
}

class _LoadedTracksState extends State<LoadedTracks> {
  ({String title, List<Track> tracks})? _got;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final got = await widget.load();
      if (mounted) setState(() => _got = got);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), got = _got;
    if (_error case final e?) {
      return ErrorList(
        key: const ValueKey('error'),
        error: e,
        retry: () {
          setState(() => _error = null);
          _load();
        },
      );
    }
    if (got == null) {
      return WheelList(
        key: const ValueKey('wait'),
        header: MessagePanel(busy: true, title: 'One moment', text: widget.waiting),
        rows: const [],
      );
    }
    if (got.tracks.isEmpty) {
      return WheelList(
        key: const ValueKey('empty'),
        header: MessagePanel(glyph: Glyph.search, title: 'Nothing here', text: widget.empty),
        rows: [WheelRow('Search', chevron: true, onSelect: app.openSearch)],
      );
    }
    final to = widget.target, many = to == null && got.tracks.length > 1;
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state]),
      builder: (_, _) {
        final on = alreadyOn(app, to);
        return WheelList(
          key: const ValueKey('list'),
          initial: many ? 1 : 0,
          rows: [
            if (many)
              WheelRow('Save as a mixtape',
                  glyph: Glyph.plus, chevron: true, onSelect: () => saveAsMixtape(app, got.tracks, got.title)),
            for (final (i, t) in got.tracks.indexed)
              trackRow(app, t,
                  onSelect: to == null ? () => app.play(got.tracks, i, label: got.title) : () => putOnTape(app, to, t),
                  glyph: on.contains(t) ? Glyph.check : null),
          ],
        );
      },
    );
  }
}

/// A failure with its reason and what to do next.
class ErrorList extends StatelessWidget {
  const ErrorList({super.key, required this.error, required this.retry, this.more = const []});
  final Object error;
  final VoidCallback retry;
  final List<WheelRow> more;

  static String title(Object e) => switch (e is AppFailure ? e.kind : FailureKind.unknown) {
        FailureKind.offline => 'No connection',
        FailureKind.needsVerification || FailureKind.blocked => 'Not allowed',
        FailureKind.unavailable => 'Not available',
        FailureKind.rateLimited => 'Too many requests',
        FailureKind.badLink => 'That link does not work',
        FailureKind.storage => 'Storage problem',
        FailureKind.unknown => 'That did not work',
      };

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final offline = error is AppFailure && (error as AppFailure).kind == FailureKind.offline;
    return WheelList(
      header: MessagePanel(glyph: offline ? Glyph.noSignal : Glyph.warn, title: title(error), text: plain(error)),
      rows: [
        WheelRow('Try again', onSelect: retry),
        ...more,
        if (offline && app.library.files.isNotEmpty)
          WheelRow('Play my files', onSelect: () => app.play(app.library.files, 0, label: 'My files')),
      ],
    );
  }
}
