library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/pixel.dart';
import '../device/pixel_field.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import 'app.dart';
import 'settings.dart';
import 'tracks.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.target});

  /// When set, selecting a result puts it on this tape side.
  final TapeTarget? target;
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _list = GlobalKey<WheelListState>();
  static const _starters = ['Lo-fi', 'Jazz', 'Ambient', 'Folk', 'Soul', 'House'];
  static const _maxRecent = 6;
  String? _asked;
  List<Track>? _found;
  Object? _error;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  MusicSource _source(App app) {
    final all = app.searchable, key = app.library.setting('source', 'audius');
    return all.firstWhere((s) => s.key == key, orElse: () => all.first);
  }

  Future<void> _search([String? _]) async {
    final app = AppScope.of(context), q = _text.text.trim();
    if (q.isEmpty) {
      _focus.requestFocus();
      return;
    }
    if (_looksLikeLink(q)) return _openLink(q);
    final run = ++_run, source = _source(app);
    _focus.unfocus();
    setState(() {
      _asked = q;
      _found = null;
      _error = null;
    });
    try {
      final found = await source.search(q);
      if (!mounted || run != _run) return;
      setState(() => _found = found);
      if (found.isNotEmpty) _remember(app, q);
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() => _error = e);
    }
    // First result, or the first way forward.
    WidgetsBinding.instance.addPostFrameCallback((_) => _list.currentState?.select(_error == null && (_found?.isNotEmpty ?? false) ? 1 : 0));
  }

  List<String> _recent(App app) {
    try {
      return (jsonDecode(app.library.setting('searches', '[]')) as List).cast<String>();
    } on Object {
      return const []; // damaged, so start again
    }
  }

  void _remember(App app, String q) {
    final list = [q, ..._recent(app).where((s) => s.toLowerCase() != q.toLowerCase())].take(_maxRecent).toList();
    unawaited(app.library.setSetting('searches', jsonEncode(list)).catchError((Object e) {
      debugPrint('The search was not remembered: $e');
    }));
  }

  void _ask(String q) {
    _text.value = TextEditingValue(text: q, selection: TextSelection.collapsed(offset: q.length));
    _search();
  }

  static bool _looksLikeLink(String s) => RegExp(r'^(https?://|www\.)\S+$', caseSensitive: false).hasMatch(s);

  void _openLink(String link) {
    final app = AppScope.of(context), source = app.sources.forLink(link);
    if (source == null && Uri.tryParse(link)?.host == 'open.spotify.com') {
      return app.nav.say('That is a Spotify link. Look for it in the Spotify section.');
    }
    if (source == null) return app.nav.say('That link is not from Audius, the Internet Archive or YouTube.');
    if (source.key == 'youtube' && !app.youtubeOn) {
      app.nav.push<void>('YouTube', (_) => const YouTubeSetting());
      return app.nav.say('That is a YouTube link. YouTube is switched off.');
    }
    app.nav.push<void>(
        'From link',
        (_) => LoadedTracks(
              load: () => source.openLink(link),
              waiting: 'Opening the link on ${source.name}.',
              empty: 'There are no songs behind that link.',
              target: widget.target,
            ));
  }

  Future<void> _paste() async {
    final app = AppScope.of(context), s = (await app.system.paste())?.trim() ?? '';
    if (!mounted) return;
    if (!_looksLikeLink(s)) return app.nav.say('There is no link to paste. Copy one first.');
    _openLink(s);
  }

  Future<void> _pickSource() async {
    final app = AppScope.of(context);
    final key = await app.nav.push<String>('Search in', (_) => const SourcePicker());
    if (key != null) await _useSource(key);
  }

  Future<void> _useSource(String key) async {
    final app = AppScope.of(context);
    await app.attempt(() => app.library.setSetting('source', key));
    if (mounted && _asked != null) await _search();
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
      listenable: Listenable.merge([app.library, app.player.state]),
      builder: (_, _) {
        final source = _source(app), found = _found, to = widget.target;
        final others = [
          for (final s in app.searchable)
            if (s != source) WheelRow('Search ${s.name}', onSelect: () => _useSource(s.key)),
        ];
        final waiting = _asked != null && found == null && _error == null;
        Widget? message;
        List<WheelRow> rows;
        if (_error case final e?) {
          final offline = e is AppFailure && e.kind == FailureKind.offline;
          message = MessagePanel(glyph: offline ? Glyph.noSignal : Glyph.warn, title: ErrorList.title(e), text: plain(e));
          rows = [
            WheelRow('Try again', onSelect: _search),
            if (offline && app.library.downloaded.isNotEmpty)
              WheelRow('Play a download', onSelect: () => app.play(app.library.downloaded, 0, label: 'Downloads')),
            if (!offline) ...others,
          ];
        } else if (waiting) {
          message = MessagePanel(busy: true, title: 'Searching', text: 'Looking for $_asked on ${source.name}.');
          rows = const [];
        } else if (found == null) {
          final recent = _recent(app);
          rows = [
            WheelRow('Paste a link', onSelect: _paste),
            for (final q in recent) WheelRow(q, glyph: Glyph.search, onSelect: () => _ask(q)),
            for (final q in _starters)
              if (recent.length < 3 && !recent.any((r) => r.toLowerCase() == q.toLowerCase()))
                WheelRow(q, glyph: Glyph.search, onSelect: () => _ask(q)),
            if (recent.isNotEmpty)
              WheelRow('Forget these searches',
                  onSelect: () => app.attempt(() => app.library.setSetting('searches', '[]'), done: 'Forgotten.')),
          ];
        } else if (found.isEmpty) {
          message = MessagePanel(
            glyph: Glyph.search,
            title: 'No songs found',
            text: '${source.name} has nothing for $_asked. Try fewer words, or look somewhere else.',
          );
          rows = [...others, WheelRow('Change the search', onSelect: _focus.requestFocus)];
        } else {
          rows = [
            for (var i = 0; i < found.length; i++)
              trackRow(app, found[i],
                  onSelect: to == null
                      ? () => app.play(found, i, label: 'Search: $_asked')
                      : () => app.addToTape(to, found[i])),
          ];
        }
        final where = WheelRow('Search in', detail: source.name, chevron: true, onSelect: _pickSource);
        return WheelList(
          key: _list,
          header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: PixelField(
                controller: _text,
                focus: _focus,
                hint: 'Song, artist or link',
                search: true,
                leading: PixelIcon(Glyph.search, color: skin.ink),
                onSubmitted: _search,
              ),
            ),
            ?message,
          ]),
          // When something went wrong, the ways forward come first.
          rows: [
            if (message == null || waiting) where,
            ...rows,
            if (message != null && !waiting) where,
          ],
        );
      },
    );
  }
}

class SourcePicker extends StatelessWidget {
  const SourcePicker({super.key});
  static const _about = {
    'audius': 'Independent artists',
    'archive': 'Live recordings and old records',
    'youtube': 'Nearly every song, in YouTube\'s own player',
  };
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), now = app.library.setting('source', 'audius');
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final all = app.searchable, at = all.indexWhere((s) => s.key == now);
        return WheelList(initial: at < 0 ? 0 : at, rows: [
          for (final s in all)
            WheelRow(s.name, sub: _about[s.key], glyph: s.key == now ? Glyph.check : null, onSelect: () => app.nav.pop(s.key)),
          if (!app.youtubeOn)
            WheelRow('YouTube',
                sub: 'Switched off',
                chevron: true,
                onSelect: () => app.nav.push<void>('YouTube', (_) => const YouTubeSetting())),
        ]);
      },
    );
  }
}
