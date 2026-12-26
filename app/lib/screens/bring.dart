/// Bringing in a playlist from somewhere else and making a mixtape of it.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../bring/finder.dart';
import '../bring/list_files.dart';
import '../bring/match.dart';
import '../bring/wanted.dart';
import '../core/models.dart';
import '../device/device_nav.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../source/source_http.dart';
import 'app.dart';
import 'mixtapes.dart';
import 'text_entry.dart';
import 'tracks.dart';

void openBring(App app) => app.nav.push<void>('Bring in', (_) => const BringScreen());

/// Starts on [list], or shows the one that is still open: there is one at a time.
void bringIn(App app, WantedList list) {
  if (list.songs.isEmpty) return app.nav.say('There are no songs on ${list.title}.');
  if (app.bringing.value case final now? when now.list != list) {
    app.nav.say('Finish ${now.list.title} first: save it or drop it.');
  } else if (app.bringing.value == null) {
    app.bring(list);
  }
  app.nav.push<void>('Bringing in', (_) => const FinderScreen(), name: 'finder');
}

class BringScreen extends StatefulWidget {
  const BringScreen({super.key});
  @override
  State<BringScreen> createState() => _BringScreenState();
}

class _BringScreenState extends State<BringScreen> {
  bool _reading = false;

  Future<void> _link(App app) async {
    final link = await TextEntry.open(
      app,
      'YouTube link',
      TextEntry(
        hint: 'Paste a playlist link',
        help: 'The playlist has to be public or unlisted.',
        maxLength: 500,
        done: 'Open it',
        check: (s) async {
          final uri = parseLink(s);
          if (uri == null || !app.music.ownsLink(uri)) {
            throw const AppFailure(FailureKind.badLink, 'That is not a YouTube link.');
          }
        },
      ),
    );
    if (link == null) return;
    app.nav.push<void>(
        'From link',
        (_) => LoadedTracks(
              load: () => app.music.openLink(link),
              waiting: 'Opening the playlist on YouTube.',
              empty: 'There are no songs behind that link.',
            ));
  }

  Future<void> _file(App app) async {
    if (_reading) return;
    setState(() => _reading = true);
    await app.attempt(() async {
      final lists = await app.system.pickLists();
      if (lists == null || !mounted) return;
      if (lists.length == 1) return bringIn(app, lists.single);
      app.nav.push<void>('Playlists', (_) => FileListsScreen(lists: lists));
    });
    if (mounted) setState(() => _reading = false);
  }

  Future<void> _typed(App app) async {
    WantedList? list;
    await TextEntry.open(
      app,
      'Song list',
      TextEntry(
        hint: 'Artist - Title',
        help: 'One song on each line, for example: Marlo Finch - Last bus home',
        maxLength: 200000,
        lines: 6,
        done: 'Find them',
        check: (s) async {
          list = readSongLines(s, title: 'My songs');
          if (list == null) throw const AppFailure(FailureKind.badLink, 'There are no songs in that text.');
        },
      ),
    );
    if (list case final l?) bringIn(app, l);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ValueListenableBuilder(
      valueListenable: app.bringing,
      builder: (_, now, _) => WheelList(
        header: const MessagePanel(
          glyph: Glyph.down,
          title: 'Bring in a playlist',
          text: 'It becomes a mixtape. The playlist itself is only read, never changed.',
        ),
        rows: [
          if (now != null)
            WheelRow('Go on with ${now.list.title}',
                glyph: Glyph.tape, chevron: true, onSelect: () => bringIn(app, now.list)),
          for (final a in app.accounts)
            WheelRow('Your ${a.service} playlists',
                sub: 'Sign in with your account',
                chevron: true,
                onSelect: () => app.nav.push<void>(a.service, (_) => AccountListsScreen(account: a))),
          WheelRow('YouTube link', sub: 'A public or unlisted playlist', chevron: true, onSelect: () => _link(app)),
          WheelRow(_reading ? 'Reading the file' : 'From a file',
              sub: 'Google Takeout, Spotify data, CSV or text', chevron: true, onSelect: () => _file(app)),
          WheelRow('Type or paste songs', sub: 'One on each line', chevron: true, onSelect: () => _typed(app)),
          WheelRow('How to get a file',
              chevron: true, onSelect: () => app.nav.push<void>('Getting a file', (_) => const FileHelpScreen())),
        ],
      ),
    );
  }
}

class FileHelpScreen extends StatelessWidget {
  const FileHelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    Widget part(String title, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: pixelText(skin.ink, 20, weight: 600)),
            const SizedBox(height: 3),
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: readingWidth), child: Text(text, style: readingText(skin.ink, size: 15.5))),
          ]),
        );
    return WheelList(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          part('YouTube', 'Go to takeout.google.com and choose only YouTube, and there only playlists. Google sends you a zip file, usually within minutes.'),
          part('Spotify', 'On your account page at spotify.com, under Privacy, ask for your account data. The zip file can take a few days.'),
          part('Anything else', 'A CSV file with a column for the title and one for the artist, an M3U list, or a text file with one song on each line.'),
          part('Then', 'Choose the file here just as it is. It is read on this device and sent nowhere.'),
        ]),
      ),
      rows: const [],
    );
  }
}

/// The playlists that were in one file.
class FileListsScreen extends StatelessWidget {
  const FileListsScreen({super.key, required this.lists});
  final List<WantedList> lists;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return WheelList(
      header: MessagePanel(title: 'Which one?', text: 'There are ${lists.length} playlists in that file. Bring them in one after the other.'),
      rows: [
        for (final l in lists)
          WheelRow(l.title, sub: count(l.songs.length, 'song'), chevron: true, onSelect: () => bringIn(app, l)),
      ],
    );
  }
}

/// Signing in, and then the playlists of that account.
class AccountListsScreen extends StatefulWidget {
  const AccountListsScreen({super.key, required this.account, this.onlySignIn = false});
  final ListAccount account;

  /// For the search only: closes once somebody is signed in.
  final bool onlySignIn;
  @override
  State<AccountListsScreen> createState() => _AccountListsScreenState();
}

class _AccountListsScreenState extends State<AccountListsScreen> {
  ListAccount get _account => widget.account;
  SignInTask? _task;
  List<AccountList>? _lists;
  Object? _error;
  bool _done = false;

  /// What is being waited for, once there is nothing left for the user to do.
  String? _busy;
  late final App _app = AppScope.of(context);

  @override
  void initState() {
    super.initState();
    if (_account.signedIn) scheduleMicrotask(_load);
  }

  Future<void> _signIn() async {
    if (_busy != null) return;
    setState(() {
      _error = null;
      _busy = 'Asking ${_account.service} for a sign-in.';
    });
    try {
      final ok = await _account.signIn((task) {
        if (mounted) setState(() => _task = task);
      });
      if (!mounted) return;
      _task = _busy = null;
      if (ok && widget.onlySignIn) {
        _app.bringing.value?.start();
        // The user may have opened something else on top meanwhile.
        if (PageScope.of(context).active) return _app.nav.pop();
        return setState(() => _done = true);
      }
      if (ok) return await _load();
      setState(() {});
      _app.nav.say('You are not signed in.');
    } catch (e) {
      _failed(e);
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _error = null;
      _busy = 'Getting your playlists.';
    });
    try {
      final lists = await _account.lists();
      if (!mounted) return;
      setState(() {
        _lists = lists;
        _busy = null;
      });
    } catch (e) {
      _failed(e);
    }
  }

  void _failed(Object e) {
    if (e is! AppFailure) debugPrint('$e');
    if (!mounted) return;
    setState(() {
      _task = _busy = null;
      _error = e;
    });
  }

  Future<void> _open(AccountList l) async {
    if (_busy != null) return;
    if (_app.bringing.value case final now?) {
      return _app.nav.say('Finish ${now.list.title} first: save it or drop it.');
    }
    void say(int n) {
      if (mounted) setState(() => _busy = n == 0 ? 'Getting the songs of ${l.title}.' : 'Getting the songs of ${l.title}. $n so far.');
    }

    say(0);
    try {
      final songs = await _account.songs(l, progress: say);
      if (!mounted) return;
      setState(() => _busy = null);
      if (PageScope.of(context).active || _app.bringing.value != null) return bringIn(_app, songs);
      // Something else is open on top by now, and stays there.
      _app.bring(songs);
      _app.nav.say('${l.title} is here. It waits under Mixtapes.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      if (!_account.signedIn) return _failed(e);
      _app.nav.say(plain(e));
    }
  }

  Future<void> _signOut() async {
    unawaited(_account.forget());
    setState(() => _lists = _error = null);
    _app.nav.say('Signed out.');
  }

  @override
  void dispose() {
    if (_task != null || _lists == null) _account.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lists = _lists, name = _account.service;
    if (_done) {
      return const WheelList(
          key: ValueKey('done'), header: MessagePanel(glyph: Glyph.check, title: 'Signed in', text: 'The search goes on.'), rows: []);
    }
    if (_task case final task?) return SignInTaskView(service: _account.service, task: task, cancel: _account.cancel);
    if (_busy case final what?) {
      return WheelList(key: const ValueKey('busy'), header: MessagePanel(busy: true, title: 'One moment', text: what), rows: const []);
    }
    if (_error case final e?) {
      return ErrorList(
        key: const ValueKey('error'),
        error: e,
        retry: _account.signedIn ? _load : _signIn,
        more: [if (_account.signedIn) WheelRow('Sign out', onSelect: _signOut)],
      );
    }
    if (lists == null) {
      return WheelList(
        key: const ValueKey('start'),
        header: MessagePanel(
          title: 'Your $name playlists',
          text: 'You sign in on ${name == 'YouTube' ? 'Google' : name}\'s own page and allow PhonL to read your playlists. It cannot change anything, '
              'does not see your password, and forgets the sign-in when it closes.',
        ),
        rows: [WheelRow('Sign in', chevron: true, onSelect: _signIn)],
      );
    }
    return WheelList(
      key: const ValueKey('lists'),
      header: lists.isEmpty ? MessagePanel(title: 'No playlists', text: 'There are no playlists of your own in this account.') : null,
      rows: [
        for (final l in lists)
          WheelRow(l.title, sub: l.count == null ? null : count(l.count!, 'song'), chevron: true, onSelect: () => _open(l)),
        WheelRow('Sign out', sub: 'PhonL forgets it anyway when it closes', onSelect: _signOut),
      ],
    );
  }
}

/// What to do in the browser meanwhile.
class SignInTaskView extends StatelessWidget {
  const SignInTaskView({super.key, required this.service, required this.task, required this.cancel});
  final String service;
  final SignInTask task;
  final VoidCallback cancel;

  Future<void> _browser(App app) async {
    if (task.code case final c?) await app.system.copy(c);
    final ok = await app.system.openSignIn(task.page);
    if (!ok) return app.nav.say('No browser could be opened.');
    if (task.code != null) app.nav.say('The code is copied.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context), code = task.code;
    final page = '${task.page.host.replaceFirst('www.', '')}${task.page.path}';
    return WheelList(
      key: const ValueKey('task'),
      header: code == null
          ? MessagePanel(busy: true, title: 'Go on in the browser', text: 'Sign in at $service there, then come back here.')
          : Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Type this code at $page, on this device or another one:', style: readingText(skin.ink, size: 15.5)),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(code, semanticsLabel: code.split('').join(' '), style: pixelText(skin.ink, 34, weight: 600)),
                ),
                const SizedBox(height: 14),
                const BusyBlocks(),
              ]),
            ),
      rows: [
        WheelRow(code == null ? 'Open the browser again' : 'Copy it and open the page', chevron: true, onSelect: () => _browser(app)),
        WheelRow('Cancel', onSelect: cancel),
      ],
    );
  }
}

/// How far the search is, and what to do with it.
class FinderScreen extends StatelessWidget {
  const FinderScreen({super.key});

  Future<void> _save(App app, SongFinder f) async {
    final rest = f.total - f.done;
    if (rest > 0 &&
        !await _sure(app, 'Save now?', '${count(rest, 'song')} of ${f.list.title} would not be looked for any more.',
            'Go on looking', 'Save what is found')) {
      return;
    }
    f.stop();
    final id = await newMixtape(app, songs: f.songs, name: f.list.title);
    if (id == null) return;
    if (app.bringing.value == f) app.bring(null);
    app.nav.pop();
    openTape(app, id);
    app.nav.say('${app.library.mixtape(id)?.title} is now one of your mixtapes.');
  }

  /// Hours of looking can be in a playlist, so no single press ends it.
  static Future<bool> _sure(App app, String title, String text, String no, String yes) async =>
      await app.nav.push<bool>(
          title,
          (_) => WheelList(
                header: MessagePanel(glyph: Glyph.warn, title: title, text: text),
                back: false,
                rows: [
                  WheelRow(no, onSelect: () => app.nav.pop(false)),
                  WheelRow(yes, onSelect: () => app.nav.pop(true)),
                ],
              )) ??
      false;

  Future<void> _drop(App app, SongFinder f) async {
    if (!await _sure(app, 'Drop it?', 'Nothing of ${f.list.title} is saved, and what was found is forgotten.', 'Keep it',
        'Drop the playlist')) {
      return;
    }
    app.nav.pop();
    if (app.bringing.value == f) app.bring(null);
    app.nav.say('Nothing was saved.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ValueListenableBuilder(
      valueListenable: app.bringing,
      builder: (context, f, _) {
        if (f == null) return const WheelList(header: MessagePanel(title: 'All done', text: ''), rows: []);
        return ListenableBuilder(
          listenable: f,
          builder: (context, _) {
            final unsure = f.where(SongState.unsure), missing = f.where(SongState.missing), have = f.songs.length;
            void show(String title, SongState s) => app.nav.push<void>(title, (_) => _Songs(finder: f, state: s));
            return WheelList(
              header: _Progress(f),
              rows: [
                if (!f.finished && !f.official)
                  if (app.accounts.where((a) => a is SongLookup && !a.signedIn).firstOrNull case final a?)
                    WheelRow('Go faster',
                        sub: 'Sign in with Google: 100 songs a day at once',
                        chevron: true,
                        onSelect: () => app.nav.push<void>(a.service, (_) => AccountListsScreen(account: a, onlySignIn: true))),
                if (have > 0)
                  WheelRow(f.finished ? 'Save as a mixtape' : 'Save what is found',
                      glyph: Glyph.plus, detail: '$have', chevron: true, onSelect: () => _save(app, f)),
                if (f.working)
                  WheelRow('Stop for now', onSelect: f.stop)
                else if (!f.finished)
                  WheelRow('Go on', glyph: Glyph.play, onSelect: f.start),
                if (unsure.isNotEmpty)
                  WheelRow('Please check', sub: 'Maybe not the right song', detail: '${unsure.length}', chevron: true,
                      onSelect: () => show('Please check', SongState.unsure)),
                if (missing.isNotEmpty)
                  WheelRow('Not found', sub: 'Look for them yourself', detail: '${missing.length}', chevron: true,
                      onSelect: () => show('Not found', SongState.missing)),
                if (f.where(SongState.found) case final found when found.isNotEmpty)
                  WheelRow('Found', detail: '${found.length}', chevron: true, onSelect: () => show('Found', SongState.found)),
                if (f.where(SongState.dropped) case final out when out.isNotEmpty)
                  WheelRow('Left out', detail: '${out.length}', chevron: true, onSelect: () => show('Left out', SongState.dropped)),
                WheelRow('Drop this playlist', onSelect: () => _drop(app, f)),
              ],
            );
          },
        );
      },
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress(this.f);
  final SongFinder f;

  String get _line => switch (f) {
        SongFinder(trouble: final e?) => '${plain(e)} What was found so far is kept.',
        SongFinder(finished: true) => [
            '${f.songs.length} of ${count(f.total, 'song')} found.',
            if (f.doubles > 0) '${f.doubles} turned out to be the same as another one.',
            if (f.list.leftOut > 0) '${f.list.leftOut} more could not be brought in.',
          ].join(' '),
        SongFinder(working: true, :final left, official: false) =>
          'Looking for them on YouTube, slowly so that it keeps answering: about ${span(left)} left. '
              'You can do something else meanwhile.',
        SongFinder(working: true) => 'Looking for them on YouTube. You can do something else meanwhile.',
        _ => 'Go on whenever you like, also another day.',
      };

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(f.list.title, style: pixelText(skin.ink, 24, weight: 600), maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: SizedBox(
              height: 12,
              child: StepBar(
                  value: f.total == 0 ? 1 : f.done / f.total,
                  on: skin.ink,
                  off: skin.tones[1],
                  semanticLabel: 'Songs looked for',
                  semanticValue: '${f.done} of ${f.total}'),
            ),
          ),
          const SizedBox(width: 12),
          ExcludeSemantics(child: Text('${f.done} of ${f.total}', style: pixelText(skin.ink, 18))),
        ]),
        const SizedBox(height: 8),
        ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: readingWidth), child: Text(_line, style: readingText(skin.ink, size: 15.5))),
      ]),
    );
  }
}

/// The songs in one state. Each opens what else it could be.
class _Songs extends StatelessWidget {
  const _Songs({required this.finder, required this.state});
  final SongFinder finder;
  final SongState state;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([finder, app.bringing]),
      builder: (_, _) {
        final all = app.bringing.value == finder ? finder.where(state) : const <int>[];
        return WheelList(
          header: all.isEmpty
              ? const MessagePanel(glyph: Glyph.check, title: 'All done', text: 'There is nothing left to look at here.')
              : state == SongState.unsure
                  ? const MessagePanel(title: 'Is this right?', text: 'Press a song to keep it or to choose another one.')
                  : null,
          rows: [
            for (final i in all)
              () {
                final wanted = finder.list.songs[i], t = finder.matchOf(i)?.track;
                return WheelRow(wanted.title.isEmpty ? t?.title ?? wanted.words : wanted.title,
                    sub: t == null ? (wanted.artist.isEmpty ? null : wanted.artist) : (state == SongState.unsure ? 'Found: ${t.title}' : t.artist),
                    detail: t == null || t.duration == Duration.zero ? null : clock(t.duration),
                    chevron: true,
                    onSelect: () => app.nav.push<void>('Which song?', (_) => _Choose(finder: finder, index: i)));
              }(),
          ],
        );
      },
    );
  }
}

class _Choose extends StatefulWidget {
  const _Choose({required this.finder, required this.index});
  final SongFinder finder;
  final int index;
  @override
  State<_Choose> createState() => _ChooseState();
}

class _ChooseState extends State<_Choose> {
  /// From the user's own search, instead of what the app found.
  List<Track>? _own;

  Future<void> _search(App app) async {
    final song = widget.finder.list.songs[widget.index];
    await TextEntry.open(
      app,
      'Search',
      TextEntry(
        hint: 'Title and artist',
        initial: song.title.isEmpty ? '' : searchWords(song),
        maxLength: 150,
        done: 'Search',
        check: (s) async {
          final found = await app.music.search(s);
          if (found.isEmpty) throw const AppFailure(FailureKind.unavailable, 'YouTube found nothing for that.');
          if (mounted) setState(() => _own = found);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context), f = widget.finder, i = widget.index;
    final song = f.list.songs[i], got = f.matchOf(i), now = got?.track;
    void done(void Function() act) {
      act();
      app.nav.pop();
    }

    return WheelList(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('You had', style: pixelText(skin.soft, 16)),
          Text(song.title.isEmpty ? song.words : song.title,
              style: pixelText(skin.ink, 22, weight: 600), maxLines: 2, overflow: TextOverflow.ellipsis),
          if (song.artist.isNotEmpty || song.duration > Duration.zero)
            Text([if (song.artist.isNotEmpty) song.artist, if (song.duration > Duration.zero) clock(song.duration)].join(', '),
                style: readingText(skin.ink, size: 15.5), maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      ),
      rows: [
        for (final t in _own ?? (got == null || got.others.isEmpty ? [?now] : got.others))
          trackRow(app, t,
              glyph: t == now ? Glyph.check : null,
              onSelect: () => done(() => t == now ? f.accept(i) : f.choose(i, t))),
        WheelRow('Search myself', glyph: Glyph.search, chevron: true, onSelect: () => _search(app)),
        WheelRow('Leave it out', onSelect: () => done(() => f.drop(i))),
      ],
    );
  }
}
