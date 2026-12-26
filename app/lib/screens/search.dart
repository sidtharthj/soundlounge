library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core/models.dart';
import '../data/codec.dart' show cleanText;
import '../device/pixel.dart';
import '../device/pixel_field.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../source/source_http.dart';
import 'app.dart';
import 'mixtapes.dart';
import 'tracks.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.target});

  /// When set, selecting a result puts it on this mixtape.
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

  /// Results while typing: the first few, some moments after the last letter.
  static const _live = 5, _leastLetters = 2, _pause = Duration(milliseconds: 450);
  Timer? _typing;
  String _typed = '';
  bool _looking = false;

  /// What [_found] are the first few results for. Null when they are all there is, or there are none.
  String? _preview;

  /// YouTube turned one down. It is then left alone until the user asks.
  bool _refused = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTyped);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  void _onTyped() {
    final q = _text.text.trim();
    if (q == _typed) return;
    _typed = q;
    _typing?.cancel();
    // Whatever is still on its way is for something else.
    _run++;
    final short = q.length < _leastLetters || _looksLikeLink(q);
    setState(() {
      _error = null;
      _looking = !short && !_refused;
      if (_asked != null && _found == null) _asked = null;
      if (short) _asked = _found = _preview = null;
    });
    if (_looking) _typing = Timer(_pause, () => _peek(q));
  }

  Future<void> _peek(String q) async {
    final app = AppScope.of(context), run = ++_run;
    try {
      final found = await app.music.search(q, limit: _live);
      if (!mounted || run != _run) return;
      setState(() {
        _looking = false;
        _asked = _preview = q;
        _found = found.take(_live).toList();
      });
    } catch (e) {
      if (!mounted || run != _run) return;
      debugPrint('Search while typing: $e');
      // Not worth a message in the middle of a word. Pressing Enter says what is wrong.
      setState(() {
        _looking = false;
        _refused = e is AppFailure && e.kind != FailureKind.offline;
        _asked = _found = _preview = null;
      });
    }
  }

  Future<void> _search([String? _]) async {
    final app = AppScope.of(context), q = _text.text.trim();
    if (q.isEmpty) {
      _focus.requestFocus();
      return;
    }
    if (_looksLikeLink(q)) return _openLink(q);
    _typing?.cancel();
    final run = ++_run;
    _focus.unfocus();
    setState(() {
      _asked = q;
      _found = _preview = null;
      _looking = false;
      _error = null;
    });
    try {
      final found = await app.music.search(q);
      if (!mounted || run != _run) return;
      _refused = false;
      setState(() => _found = found);
      if (found.isNotEmpty) _remember(app, q);
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() => _error = e);
    }
    // First result, or the first way forward.
    WidgetsBinding.instance.addPostFrameCallback((_) => _list.currentState?.select(0));
  }

  List<String> _recent(App app) {
    try {
      final list = jsonDecode(app.library.setting('searches', '[]')) as List;
      return [for (final s in list.whereType<String>().take(_maxRecent)) cleanText(s)];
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
    final app = AppScope.of(context), uri = parseLink(link);
    if (uri == null || !app.music.ownsLink(uri)) return app.nav.say('That is not a YouTube link.');
    app.nav.push<void>(
        'From link',
        (_) => LoadedTracks(
              load: () => app.music.openLink(link),
              waiting: 'Opening the link on YouTube.',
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

  @override
  void dispose() {
    _typing?.cancel();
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
        final found = _found, to = widget.target, on = alreadyOn(app, to);
        final waiting = _asked != null && found == null && _error == null;
        Widget? message;
        List<WheelRow> rows;
        if (_error case final e?) {
          final offline = e is AppFailure && e.kind == FailureKind.offline;
          message = MessagePanel(glyph: offline ? Glyph.noSignal : Glyph.warn, title: ErrorList.title(e), text: plain(e));
          rows = [
            WheelRow('Try again', onSelect: _search),
            if (offline && app.library.files.isNotEmpty)
              WheelRow('Play my files', onSelect: () => app.play(app.library.files, 0, label: 'My files')),
          ];
        } else if (waiting) {
          message = MessagePanel(busy: true, title: 'Searching', text: 'Looking for $_asked on YouTube.');
          rows = const [];
        } else if (found == null && _typed.length >= _leastLetters && !_looksLikeLink(_typed)) {
          rows = [
            WheelRow(_looking ? 'Looking on YouTube' : 'Search for $_typed', glyph: Glyph.search, quiet: _looking, onSelect: _search),
          ];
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
        } else if (found.isEmpty && _preview != null) {
          rows = [WheelRow('Nothing yet, search anyway', glyph: Glyph.search, onSelect: _search)];
        } else if (found.isEmpty) {
          message = MessagePanel(
            glyph: Glyph.search,
            title: 'No songs found',
            text: 'YouTube has nothing for $_asked. Try fewer words.',
          );
          rows = [WheelRow('Change the search', onSelect: _focus.requestFocus)];
        } else {
          rows = [
            for (var i = 0; i < found.length; i++)
              trackRow(app, found[i],
                  onSelect: to == null
                      ? () {
                          if (_preview case final q?) _remember(app, q);
                          app.play(found, i, label: 'Search: $_asked');
                        }
                      : () => putOnTape(app, to, found[i]),
                  glyph: on.contains(found[i]) ? Glyph.check : null),
            if (_preview != null) WheelRow('All results', glyph: Glyph.search, chevron: true, onSelect: _search),
          ];
        }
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
          rows: rows,
        );
      },
    );
  }
}
