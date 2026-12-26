/// Looks for the songs of a playlist on YouTube, one after the other, while the app goes on.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../data/codec.dart';
import 'match.dart';
import 'wanted.dart';

enum SongState { waiting, found, unsure, missing, dropped }

/// Between two requests. YouTube's own site takes many quick searches for a robot's and then stops answering for a
/// while, so there the app is as slow as a person. The official search does not mind.
typedef Paces = ({Duration search, Duration video, Duration official});

class SongFinder extends ChangeNotifier {
  SongFinder(this.list, this._music, {SongLookup? lookup, this.paces = usual})
      : _lookup = lookup,
        _got = [for (final s in list.songs) if (s.track case final t?) Match(track: t, sure: true) else null] {
    _at = _next(0);
  }

  static const usual = (
    search: Duration(seconds: 7),
    video: Duration(seconds: 1),
    official: Duration(milliseconds: 300),
  );

  /// What [toJson] gave. Throws when it is something else.
  factory SongFinder.fromJson(Map<String, Object?> j, MusicSource music, {SongLookup? lookup, Paces paces = usual}) {
    Track? track(Object? x) => x == null ? null : storedTrack(x);
    final entries = (j['songs']! as List).cast<Map<String, Object?>>();
    final f = SongFinder(
      WantedList(title: j['title']! as String, leftOut: j['leftOut']! as int, songs: [
        for (final e in entries)
          WantedSong(
              title: e['title'] as String? ?? '',
              artist: e['artist'] as String? ?? '',
              duration: Duration(milliseconds: e['ms'] as int? ?? 0),
              videoId: e['video'] as String?),
      ]),
      music,
      lookup: lookup,
      paces: paces,
    );
    for (final (i, e) in entries.indexed) {
      if (e['done'] != true) continue;
      final t = track(e['track']);
      f._got[i] = Match(track: t, sure: e['sure'] == true, others: [for (final o in e['others'] as List? ?? const []) ?track(o)]);
      if (e['dropped'] == true) f._dropped.add(i);
    }
    f._at = f._next(0);
    return f;
  }

  Map<String, Object?> toJson() => {
        'title': list.title,
        'leftOut': list.leftOut,
        'songs': [
          for (final (i, s) in list.songs.indexed)
            {
              if (s.title.isNotEmpty) 'title': s.title,
              if (s.artist.isNotEmpty) 'artist': s.artist,
              if (s.duration > Duration.zero) 'ms': s.duration.inMilliseconds,
              if (s.videoId != null) 'video': s.videoId,
              if (_got[i] case final m?) ...{
                'done': true,
                if (m.track case final t?) 'track': t.toJson(),
                if (stateOf(i) == SongState.found) 'sure': true
                else if (m.others.isNotEmpty) 'others': [for (final t in m.others.take(6)) t.toJson()],
                if (_dropped.contains(i)) 'dropped': true,
              },
            },
        ],
      };

  final WantedList list;
  final MusicSource _music;
  final SongLookup? _lookup;
  final Paces paces;

  final List<Match?> _got;
  final Set<int> _dropped = {}, _checked = {};
  late int _at;
  int _run = 0, _troubles = 0;

  /// How often the song at hand was asked for in vain.
  int _tries = 0;
  bool _working = false, _closed = false;
  Timer? _rest;

  bool get working => _working;

  /// Why it stopped by itself. Null while it works, when it is done, and when the user stopped it.
  Object? get trouble => _trouble;
  Object? _trouble;

  int get total => _got.length;
  int get done => _got.where((m) => m != null).length;
  bool get finished => _at >= total;

  bool get official => _lookup?.canLook ?? false;

  /// How long the rest takes, roughly, and at least a minute.
  Duration get left {
    var time = Duration.zero;
    for (var i = _at; i < total; i++) {
      if (_got[i] != null || official) continue;
      time += (list.songs[i].videoId == null ? paces.search : paces.video) + const Duration(seconds: 2);
    }
    return Duration(minutes: math.max(1, (time.inSeconds / 60).round()));
  }

  Match? matchOf(int i) => _got[i];
  SongState stateOf(int i) => switch (_got[i]) {
        _ when _dropped.contains(i) => SongState.dropped,
        null => SongState.waiting,
        Match(track: null) => SongState.missing,
        Match(sure: false) when !_checked.contains(i) => SongState.unsure,
        _ => SongState.found,
      };

  List<int> where(SongState s) => [for (var i = 0; i < total; i++) if (stateOf(i) == s) i];

  Iterable<Track> get _all sync* {
    for (var i = 0; i < total; i++) {
      if (_got[i]?.track case final t? when !_dropped.contains(i)) yield t;
    }
  }

  /// What the mixtape gets: every song that is there, in order, also those nobody has checked. Each is kept once.
  List<Track> get songs => _all.toSet().toList();

  /// Songs that turned out to be the same as another one.
  int get doubles => _all.length - _all.toSet().length;

  int _next(int from) {
    while (from < total && _got[from] != null) {
      from++;
    }
    return from;
  }

  void start() {
    if (_working || finished || _closed) return;
    _working = true;
    _trouble = null;
    _troubles = _tries = 0;
    notifyListeners();
    unawaited(_step(++_run));
  }

  Future<void> _step(int run) async {
    final i = _at, song = list.songs[i];
    final Duration pause;
    try {
      pause = await _look(i, song, () => run == _run);
      _troubles = 0;
      // YouTube now and then answers a search with nothing at all, so that is believed the second time.
      if (run == _run && song.videoId == null && (_got[i]?.others.isEmpty ?? false) && _got[i]!.track == null && _tries++ == 0) {
        _got[i] = null;
        return _again(run, pause);
      }
    } catch (e) {
      if (run != _run) return;
      // One song that is gone or unreadable is not found, a search only after another try. After three songs in a row
      // it is not about the song. A refusal is about all of them.
      final one = e is AppFailure && e.cause is! int && (e.kind == FailureKind.unavailable || e.kind == FailureKind.unknown);
      if (!one) return _stop(e);
      if (song.videoId == null && _tries++ == 0) return _again(run, paces.search);
      if (++_troubles > (song.videoId == null ? 2 : 9)) return _stop(e);
      return _go(i, run, song.videoId == null ? paces.search : paces.video);
    }
    if (run == _run) _go(i, run, pause);
  }

  void _again(int run, Duration pause) => _rest = Timer(pause, () => unawaited(_step(run)));

  void _go(int i, int run, Duration pause) {
    _tries = 0;
    // The user may have chosen this very song meanwhile.
    _got[i] ??= const Match();
    _at = _next(i);
    if (finished) return _stop(null);
    notifyListeners();
    _again(run, pause);
  }

  /// Fills in song [i], and more when they come with it. Answers how long to wait before the next.
  Future<Duration> _look(int i, WantedSong song, bool Function() still) async {
    void put(int i, Match m) {
      if (still()) _got[i] ??= m;
    }

    final lookup = official ? _lookup : null;
    if (song.videoId == null) {
      final words = searchWords(song);
      put(i, bestMatch(song, lookup == null ? await _music.search(words, limit: 10) : await lookup.look(words)));
      return lookup == null ? paces.search : paces.official;
    }
    if (lookup == null) {
      put(i, Match(track: await _music.video(song.videoId!), sure: true));
      return paces.video;
    }
    final some = <int, String>{};
    for (var n = i; n < total && some.length < 50; n++) {
      if (list.songs[n].videoId case final id? when _got[n] == null) some[n] = id;
    }
    final known = await lookup.videos(some.values.toSet());
    some.forEach((n, id) => put(n, Match(track: known[id], sure: true)));
    return paces.official;
  }

  void _stop(Object? why) {
    _run++;
    _rest?.cancel();
    _working = false;
    _trouble = why;
    if (!_closed) notifyListeners();
  }

  void stop() {
    if (_working) _stop(null);
  }

  /// The user's own choice for song [i].
  void choose(int i, Track t) {
    final had = _got[i]?.others ?? const [];
    _got[i] = Match(track: t, sure: true, others: [t, ...had.where((x) => x != t)]);
    _dropped.remove(i);
    _at = _next(_at);
    if (_working && finished) return _stop(null);
    notifyListeners();
  }

  void accept(int i) {
    if (_checked.add(i) | _dropped.remove(i)) notifyListeners();
  }

  void drop(int i) {
    if (_dropped.add(i)) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _run++;
    _rest?.cancel();
    super.dispose();
  }
}
