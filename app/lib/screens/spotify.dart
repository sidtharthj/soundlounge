/// The Spotify section: setting it up, the user's own lists, and where the music plays.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/pixel.dart';
import '../device/pixel_field.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../spotify/spotify_link.dart';
import 'app.dart';
import 'text_entry.dart';
import 'tracks.dart';

/// Shows whatever comes next: the setup, signing in, or the user's lists.
class SpotifyScreen extends StatefulWidget {
  const SpotifyScreen({super.key});
  @override
  State<SpotifyScreen> createState() => _SpotifyScreenState();
}

class _SpotifyScreenState extends State<SpotifyScreen> {
  late App app;
  late SpotifyLink link;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    app = AppScope.of(context);
    link = app.spotify!;
    if (_asked) return;
    _asked = true;
    // The app may have been open for days.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(link.refreshIfOld()));
  }

  void _open(String title, Widget page) => app.nav.push<void>(title, (_) => page);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: link,
        builder: (_, _) {
          if (!link.isReady) {
            if (link.trouble case final e?) {
              return ErrorList(key: const ValueKey('error'), error: e, retry: link.refreshIfOld);
            }
            return const WheelList(
                key: ValueKey('wait'), rows: [], header: MessagePanel(busy: true, title: 'One moment', text: ''));
          }
          if (link.isLinked) return _menu();
          return link.clientId == null ? const SpotifySetup(key: ValueKey('setup')) : _signIn();
        },
      );

  Widget _signIn() => WheelList(
        key: ValueKey('sign in ${link.signingIn}'),
        header: link.signingIn
            ? const MessagePanel(
                busy: true,
                title: 'Look at your browser',
                text: 'Sign in to Spotify there and agree. If the page shows an error, cancel and check the setup steps.')
            : const MessagePanel(
                title: 'Sign in to Spotify',
                text: 'Your browser opens for this, so SoundLounge never sees your password. You need Spotify Premium.'),
        rows: [
          if (link.signingIn)
            WheelRow('Cancel', onSelect: link.cancelSignIn)
          else ...[
            WheelRow('Sign in', chevron: true, onSelect: () => app.attempt(link.signIn)),
            WheelRow('Show the setup steps', chevron: true, onSelect: () => _open('Set up Spotify', const SpotifySetup())),
            // The sign-in can end by itself; what was fetched before is still here until this is chosen.
            if (link.likedCount + link.recentCount + link.playlists.length > 0)
              WheelRow('Delete Spotify data', chevron: true, onSelect: () => _open('Disconnect', const SpotifyDisconnect())),
          ],
        ],
      );

  Widget _menu() {
    final going = link.progress != null, n = link.playlists.length;
    return WheelList(
      key: const ValueKey('menu'),
      header: _Status(link),
      rows: [
        WheelRow('Liked songs',
            detail: _n(link.likedCount),
            chevron: true,
            onSelect: () => _open('Liked on Spotify',
                SpotifySongs(load: link.liked, label: 'Liked on Spotify', empty: 'Songs you like on Spotify are listed here.'))),
        WheelRow('Playlists', detail: _n(n), chevron: true, onSelect: () => _open('Spotify playlists', const SpotifyPlaylists())),
        WheelRow('Recently played',
            detail: _n(link.recentCount),
            chevron: true,
            onSelect: () => _open('Recent on Spotify',
                SpotifySongs(load: link.recent, label: 'Recent on Spotify', empty: 'The last songs you played on Spotify are listed here.'))),
        WheelRow('Search Spotify', chevron: true, onSelect: () => _open('Search Spotify', const SpotifySearch())),
        WheelRow('Play on', detail: link.device?.name ?? 'Automatic', chevron: true, onSelect: () => _open('Play on', const SpotifyDevices())),
        WheelRow(going ? 'Stop updating' : (link.trouble != null ? 'Carry on updating' : 'Update now'),
            onSelect: going ? link.stopUpdate : link.update),
        WheelRow('Open Spotify', onSelect: () => _openSpotify(app)),
        WheelRow('Disconnect', chevron: true, onSelect: () => _open('Disconnect', const SpotifyDisconnect())),
      ],
    );
  }

  static String? _n(int n) => n == 0 ? null : '$n';
}

Future<void> _openSpotify(App app, [Uri? page]) async {
  if (!await app.spotify!.openInSpotify(page)) app.nav.say('Spotify could not be opened. Is the app installed?');
}

/// Whose lists these are, how fresh, and what is happening to them.
class _Status extends StatelessWidget {
  const _Status(this.link);
  final SpotifyLink link;

  static String _when(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 2) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} minutes ago';
    if (d.inDays < 1) return '${count(d.inHours, 'hour')} ago';
    return '${count(d.inDays, 'day')} ago';
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context), p = link.progress, at = link.updatedAt, bad = link.trouble;
    final String text;
    if (p != null) {
      final where = p.total > 0 ? ', ${p.done} of ${p.total}' : '';
      text = p.resting ? 'Spotify asked for a short break. This goes on by itself.' : 'Fetching ${p.what}$where.';
    } else if (bad != null) {
      text = 'The update stopped. ${bad.message}';
    } else {
      text = [
        at == null ? 'Not everything is here yet.' : 'Updated ${_when(at)}.',
        if (link.skipped > 0) '${count(link.skipped, 'entry', 'entries')} left out: podcasts, your own files or songs Spotify has withdrawn.',
      ].join(' ');
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('From Spotify, for ${link.userName ?? 'you'}', style: pixelText(skin.ink, 18), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Text(text, style: readingText(skin.ink, size: 14.5)),
        if (p != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: p.total > 0
                ? SizedBox(height: 14, child: StepBar(value: p.done / p.total, on: skin.ink, off: skin.tones[1]))
                : const BusyBlocks(),
          ),
      ]),
    );
  }
}

/// The one-time setup, a step to a page so that every step fits the screen.
class SpotifySetup extends StatefulWidget {
  const SpotifySetup({super.key});
  @override
  State<SpotifySetup> createState() => _SpotifySetupState();
}

class _SpotifySetupState extends State<SpotifySetup> {
  int _step = 0;

  static const _steps = [
    (
      'Open the Spotify page',
      'Spotify wants everyone to register their own player. It is free, takes a few minutes and is done once. You need Spotify Premium. Sign in on the page with your own account.'
    ),
    (
      'Create an app there',
      'Press Create app. Choose any name and description, for example My pocket player. Where it asks which API you will use, tick Web API.'
    ),
    (
      'Add two addresses',
      'Under Redirect URIs, add both of these exactly as they are. The first is for computers, the second for Android. Then save.'
    ),
    (
      'Copy the client id',
      'Open the settings of the app you made and copy its client id. The client secret is not needed, so keep that to yourself.'
    ),
  ];

  void _go(int step) => setState(() => _step = step);

  Future<void> _enter(App app) async {
    final link = app.spotify!;
    final done = await TextEntry.open(
        app,
        'Client id',
        TextEntry(
            hint: 'Client id',
            help: '32 letters and numbers.',
            initial: link.clientId ?? '',
            done: 'Save',
            check: link.setClientId));
    if (done == null) return;
    // Opened again from the sign-in page, which is waiting underneath.
    if (app.nav.top.title.value == 'Set up Spotify') app.nav.pop();
    app.nav.say('Saved. Now sign in.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (title, text) = _steps[_step];
    WheelRow copy(String what, String address) =>
        WheelRow(what, sub: address, onSelect: () => app.attempt(() => app.system.copy(address), done: 'Copied.'));
    return WheelList(
      key: ValueKey(_step),
      onMenu: () {
        if (_step == 0) return false;
        _go(_step - 1);
        return true;
      },
      header: MessagePanel(title: title, text: 'Step ${_step + 1} of ${_steps.length}. $text'),
      rows: [
        ...switch (_step) {
          0 => [
              WheelRow('Open the page', sub: 'developer.spotify.com', onSelect: () async {
                if (!await app.system.openLink(Uri.parse('https://developer.spotify.com/dashboard'))) {
                  app.nav.say('No browser could be opened. Go to developer.spotify.com/dashboard.');
                }
              }),
            ],
          2 => [copy('Copy the first', spotifyDesktopAddress), copy('Copy the second', spotifyAndroidAddress)],
          3 => [WheelRow('Enter the client id', chevron: true, onSelect: () => _enter(app))],
          _ => const <WheelRow>[],
        },
        if (_step < _steps.length - 1) WheelRow('Next step', chevron: true, onSelect: () => _go(_step + 1)),
        if (_step > 0) WheelRow('Step back', onSelect: () => _go(_step - 1)),
      ],
    );
  }
}

/// The attribution Spotify asks for wherever its songs are listed.
class _From extends StatelessWidget {
  const _From([this.more]);
  final String? more;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
      child: Text(['From Spotify', ?more].join(', '), style: readingText(skin.ink, size: 14.5)),
    );
  }
}

/// A list of songs kept on this device. Rows are made once, not on every notice from the player:
/// there may be thousands.
class SpotifySongs extends StatefulWidget {
  const SpotifySongs({super.key, required this.load, required this.label, required this.empty, this.page});
  final Future<List<Track>> Function() load;
  final String label, empty;

  /// The list at Spotify.
  final Uri? page;
  @override
  State<SpotifySongs> createState() => _SpotifySongsState();
}

class _SpotifySongsState extends State<SpotifySongs> {
  late App app;
  int? _version;
  List<Track>? _songs;
  Object? _error;
  Track? _now;
  List<WheelRow> _rows = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    app = AppScope.of(context);
    _refresh();
    app.spotify!
      ..removeListener(_refresh)
      ..addListener(_refresh);
    app.player.state
      ..removeListener(_onPlayer)
      ..addListener(_onPlayer);
  }

  Future<void> _refresh() async {
    final version = app.spotify!.version;
    if (version == _version) return;
    _version = version;
    try {
      final songs = await widget.load();
      if (!mounted || version != _version) return;
      setState(() {
        _songs = songs;
        _error = null;
        _fill();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _onPlayer() {
    if (app.player.state.value.current != _now) setState(_fill);
  }

  void _fill() {
    final songs = _songs ?? const <Track>[];
    _now = app.player.state.value.current;
    _rows = spotifyRows(app, songs, widget.label);
  }

  @override
  void dispose() {
    app.spotify!.removeListener(_refresh);
    app.player.state.removeListener(_onPlayer);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page, songs = _songs;
    final open = [if (page != null) WheelRow('Open in Spotify', onSelect: () => _openSpotify(app, page))];
    if (_error case final e?) {
      return ErrorList(
          key: const ValueKey('error'),
          error: e,
          retry: () {
            setState(() => _error = _version = null);
            _refresh();
          });
    }
    if (songs == null) {
      return const WheelList(key: ValueKey('wait'), rows: [], header: MessagePanel(busy: true, title: 'One moment', text: ''));
    }
    if (songs.isEmpty) {
      final coming = app.spotify!.progress != null;
      return WheelList(
        key: ValueKey('empty $coming'),
        header: MessagePanel(
            busy: coming,
            title: coming ? 'On their way' : 'No songs here',
            text: coming ? 'These songs are still being fetched from Spotify.' : widget.empty),
        rows: [...open, WheelRow('Back', onSelect: app.nav.pop)],
      );
    }
    return WheelList(key: const ValueKey('list'), header: _From(count(songs.length, 'song')), rows: [..._rows, ...open]);
  }
}

List<WheelRow> spotifyRows(App app, List<Track> songs, String label) => [
      for (var i = 0; i < songs.length; i++)
        trackRow(app, songs[i],
            onSelect: () => app.play(songs, i, label: label),
            extra: [WheelRow('Open in Spotify', onSelect: () => _openSpotify(app, Uri.parse(songs[i].link!)))]),
    ];

class SpotifyPlaylists extends StatelessWidget {
  const SpotifyPlaylists({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), link = app.spotify!;
    return ListenableBuilder(
      listenable: link,
      builder: (_, _) {
        final all = link.playlists, coming = link.progress != null;
        if (all.isEmpty) {
          return WheelList(
            key: const ValueKey('empty'),
            header: MessagePanel(
                busy: coming,
                title: coming ? 'On their way' : 'No playlists',
                text: coming ? 'Your playlists are still being fetched.' : 'Playlists you make on Spotify are listed here after an update.'),
            rows: [WheelRow('Back', onSelect: app.nav.pop)],
          );
        }
        return WheelList(key: const ValueKey('list'), header: _From(count(all.length, 'playlist')), rows: [
          for (final p in all)
            WheelRow(p.title,
                sub: p.shared ? p.owner : 'Followed, by ${p.owner}',
                detail: p.shared && p.total > 0 ? '${p.total}' : null,
                chevron: true,
                onSelect: () => app.nav.push<void>(p.title, (_) => _page(app, link, p))),
        ]);
      },
    );
  }

  static Widget _page(App app, SpotifyLink link, SpotifyPlaylist p) => p.shared
      ? SpotifySongs(
          load: () => link.playlistSongs(p.id), label: p.title, page: p.link, empty: 'There are no songs in this playlist, or they have not been fetched yet.')
      : WheelList(
          header: const MessagePanel(
              title: 'Only on Spotify', text: 'Spotify does not share the songs of playlists you only follow. You can play this one in the Spotify app.'),
          rows: [
            WheelRow('Open in Spotify', onSelect: () => _openSpotify(app, p.link)),
            WheelRow('Back', onSelect: app.nav.pop),
          ],
        );
}

class SpotifySearch extends StatefulWidget {
  const SpotifySearch({super.key});
  @override
  State<SpotifySearch> createState() => _SpotifySearchState();
}

class _SpotifySearchState extends State<SpotifySearch> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _list = GlobalKey<WheelListState>();
  String? _asked;
  List<Track>? _found;
  Object? _error;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  Future<void> _search([String? _]) async {
    final q = _text.text.trim(), run = ++_run;
    if (q.isEmpty) return _focus.requestFocus();
    _focus.unfocus();
    setState(() {
      _asked = q;
      _found = null;
      _error = null;
    });
    try {
      final found = await AppScope.of(context).spotify!.search(q);
      if (!mounted || run != _run) return;
      setState(() => _found = found);
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() => _error = e);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _list.currentState?.select(0));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context);
    return ListenableBuilder(
      listenable: app.player.state,
      builder: (_, _) {
        final found = _found, asked = _asked;
        Widget? message;
        var rows = <WheelRow>[];
        if (_error case final e?) {
          final offline = e is AppFailure && e.kind == FailureKind.offline;
          message = MessagePanel(glyph: offline ? Glyph.noSignal : Glyph.warn, title: ErrorList.title(e), text: plain(e));
          rows = [WheelRow('Try again', onSelect: _search)];
        } else if (asked == null) {
          rows = [WheelRow('Search', onSelect: _search)];
        } else if (found == null) {
          message = MessagePanel(busy: true, title: 'Searching', text: 'Looking for $asked on Spotify.');
        } else if (found.isEmpty) {
          message = MessagePanel(glyph: Glyph.search, title: 'No songs found', text: 'Spotify has nothing for $asked. Try fewer words.');
          rows = [WheelRow('Change the search', onSelect: _focus.requestFocus)];
        } else {
          rows = [
            ...spotifyRows(app, found, 'Spotify search: $asked'),
            WheelRow('More on Spotify',
                onSelect: () => _openSpotify(app, Uri.https('open.spotify.com', '/search/$asked'))),
          ];
        }
        return WheelList(
          key: _list,
          header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: PixelField(
                controller: _text,
                focus: _focus,
                hint: 'Song or artist',
                search: true,
                leading: PixelIcon(Glyph.search, color: skin.ink),
                onSubmitted: _search,
              ),
            ),
            if (message == null) const _From(),
            ?message,
          ]),
          rows: rows,
        );
      },
    );
  }
}

class SpotifyDevices extends StatefulWidget {
  const SpotifyDevices({super.key});
  @override
  State<SpotifyDevices> createState() => _SpotifyDevicesState();
}

class _SpotifyDevicesState extends State<SpotifyDevices> {
  List<SpotifyDevice>? _all;
  Object? _error;

  static const _kinds = {'Computer': 'Computer', 'Smartphone': 'Phone', 'Tablet': 'Tablet', 'Speaker': 'Speaker', 'TV': 'Television'};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_all == null) _look();
  }

  Future<void> _look() async {
    setState(() => _all = _error = null);
    try {
      final all = await AppScope.of(context).spotify!.devices();
      if (mounted) setState(() => _all = all);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), link = app.spotify!, all = _all, chosen = link.device;
    if (_error case final e?) return ErrorList(key: const ValueKey('error'), error: e, retry: _look);
    if (all == null) {
      return WheelList(
          key: const ValueKey('wait'),
          header: const MessagePanel(busy: true, title: 'One moment', text: 'Asking Spotify for your devices.'),
          rows: [WheelRow('Cancel', onSelect: app.nav.pop)]);
    }
    Future<void> use(SpotifyDevice? d) async {
      final done = 'Spotify plays on ${d?.name ?? 'the device it used last'}.';
      if (await app.attempt(() => link.chooseDevice(d), done: done) && mounted) app.nav.pop();
    }

    return WheelList(
      key: const ValueKey('list'),
      header: all.isEmpty
          ? const MessagePanel(title: 'No devices', text: 'Open the Spotify app on this device or another one, then look again.')
          : null,
      rows: [
        WheelRow('Automatic', sub: 'Where Spotify played last, or here', glyph: chosen == null ? Glyph.check : null, onSelect: () => use(null)),
        for (final d in all)
          WheelRow(d.name,
              sub: '${_kinds[d.type] ?? 'Other device'}${d.active ? ', in use' : ''}',
              glyph: d.id == chosen?.id ? Glyph.check : null,
              onSelect: () => use(d)),
        WheelRow('Look again', onSelect: _look),
        WheelRow('Open Spotify', onSelect: () => _openSpotify(app)),
      ],
    );
  }
}

class SpotifyDisconnect extends StatelessWidget {
  const SpotifyDisconnect({super.key});

  static Future<void> _go(App app) async {
    final p = app.player;
    final ok = await app.attempt(() async {
      if (p.state.value.queue.any((t) => t.source == 'spotify')) {
        if (const {PlayerStatus.playing, PlayerStatus.loading}.contains(p.state.value.status)) await p.toggle();
        for (var i = p.state.value.queue.length - 1; i >= 0; i--) {
          await p.removeAt(i);
        }
      }
      await app.spotify!.disconnect();
    }, done: 'Spotify is disconnected and its data is deleted.');
    if (ok) app.nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return WheelList(
      header: const MessagePanel(
          title: 'Disconnect Spotify?',
          text: 'This deletes your Spotify lists and sign-in from this device. Nothing changes on Spotify itself.'),
      rows: [
        WheelRow('Keep it', onSelect: app.nav.pop),
        WheelRow('Disconnect and delete', onSelect: () => _go(app)),
        WheelRow('Manage access at Spotify', sub: 'spotify.com/account/apps', onSelect: () async {
          if (!await app.system.openLink(Uri.parse('https://www.spotify.com/account/apps/'))) app.nav.say('No browser could be opened.');
        }),
      ],
    );
  }
}
