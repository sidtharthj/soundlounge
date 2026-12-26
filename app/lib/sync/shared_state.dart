/// What the devices of one user share, and how two versions of it become one.
///
/// Every device has its own copy and keeps for each like, each mixtape and each song on a side when it was last
/// changed. [SharedState.merge] keeps the latest of everything. It does not matter in which order, or how often, copies
/// are merged: all devices end up with the same. So nobody ever has to be asked which version is the right one, and a
/// song put on a mixtape here does not undo one put on it there.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import '../core/models.dart';
import '../data/codec.dart';
import '../data/tape_rules.dart';

/// The library as the user sees it, without what only concerns this device.
class SharedView {
  const SharedView({this.liked = const [], this.recent = const [], this.tapes = const [], this.settings = const {}});
  final List<Track> liked, recent;
  final List<Mixtape> tapes;
  final Map<String, Object> settings;
}

/// A copy made by a newer version of the app, which this one would misunderstand.
class NewerCopy implements Exception {
  const NewerCopy();
}

/// When something was last put there, or below zero when it was last taken away. In microseconds, but only the order
/// counts: a device whose clock is behind goes on from the latest time it has seen.
typedef Mark = int;

Mark _later(Mark? a, Mark? b) {
  if (a == null || b == null) return a ?? b!;
  final d = a.abs() - b.abs();
  return d != 0 ? (d > 0 ? a : b) : max(a, b);
}

bool _on(Mark? m) => m != null && m > 0;

Map<String, T> _join<T>(Map<String, T> a, Map<String, T> b, T Function(T, T) both) => {
      ...a,
      for (final e in b.entries) e.key: a.containsKey(e.key) ? both(a[e.key] as T, e.value) : e.value,
    };

class _Side {
  const _Side({this.order = const [], this.at = 0, this.marks = const {}});

  /// The songs as somebody saw them [at] that time. What others added meanwhile is only in [marks].
  final List<String> order;
  final int at;
  final Map<String, Mark> marks;

  int get last => marks.values.fold(at, (n, m) => max(n, m.abs()));

  List<String> get songs {
    final known = {...order};
    final added = [for (final e in marks.entries) if (_on(e.value) && !known.contains(e.key)) e.key]
      ..sort((x, y) => marks[x] != marks[y] ? marks[x]! - marks[y]! : x.compareTo(y));
    return [...order.where((id) => _on(marks[id])), ...added];
  }

  _Side merge(_Side o) {
    final mine = at != o.at ? at > o.at : _compare(order, o.order) >= 0;
    return _Side(order: mine ? order : o.order, at: max(at, o.at), marks: _join(marks, o.marks, _later));
  }

  static int _compare(List<String> a, List<String> b) =>
      a.length != b.length ? a.length - b.length : a.join(' ').compareTo(b.join(' '));

  /// [adding] leaves alone what is missing in [now].
  _Side absorb(List<String> now, int time, {required bool adding}) {
    final before = songs;
    if (_same(before, now)) return this;
    final here = now.toSet(), there = before.toSet();
    final marks = {
      ...this.marks,
      for (final id in now) if (!there.contains(id)) id: time,
      if (!adding) for (final id in before) if (!here.contains(id)) id: -time,
    };
    return _Side(order: adding ? [...before, ...now.where((id) => !there.contains(id))] : now, at: time, marks: marks);
  }

  Map<String, Object?> toJson() => {'at': at, 'order': order, 'marks': _sorted(marks)};

  factory _Side.fromJson(Object? json) {
    final j = json! as Map;
    final marks = _marks(j['marks']);
    final order = [for (final id in j['order'] as List) id as String];
    if (order.toSet().length != order.length || !order.every(marks.containsKey)) throw const FormatException('order');
    return _Side(at: _time(j['at']), order: order, marks: marks);
  }
}

class _Tape {
  const _Tape({
    required this.created,
    this.gone = 0,
    this.at = 0,
    this.title = '',
    this.note = '',
    this.label = 0,
    this.a = const _Side(),
    this.b = const _Side(),
  });

  final int created;

  /// When it was deleted. Whatever was changed after that brings it back: better once too often than lost.
  final int gone;

  /// When its [title], [note] and [label] were last changed.
  final int at;
  final String title, note;
  final int label;
  final _Side a, b;

  int get last => [at, a.last, b.last].reduce(max);
  bool get there => last > gone;

  /// Of a deleted one, only that is kept.
  _Tape get _tidy => there ? this : _Tape(created: created, gone: gone);

  _Tape merge(_Tape o) {
    String face(_Tape t) => jsonEncode([t.title, t.note, t.label]);
    final mine = at != o.at ? at > o.at : face(this).compareTo(face(o)) >= 0, t = mine ? this : o;
    return _Tape(
      created: min(created, o.created),
      gone: max(gone, o.gone),
      at: t.at,
      title: t.title,
      note: t.note,
      label: t.label,
      a: a.merge(o.a),
      b: b.merge(o.b),
    )._tidy;
  }

  static List<String> _ids(List<Track> songs) => [for (final t in songs) t.id];

  _Tape absorb(Mixtape m, int time, {required bool adding}) {
    final face = !adding && (m.title != title || m.note != note || m.labelColor != label);
    return _Tape(
      created: created,
      gone: gone,
      at: face ? time : at,
      title: face ? m.title : title,
      note: face ? m.note : note,
      label: face ? m.labelColor : label,
      a: a.absorb(_ids(m.sideA), time, adding: adding),
      b: b.absorb(_ids(m.sideB), time, adding: adding),
    );
  }

  static _Tape begin(Mixtape m, int time, int gone) =>
      _Tape(created: m.createdAt.microsecondsSinceEpoch, gone: gone, at: time, title: m.title, note: m.note, label: m.labelColor)
          .absorb(m, time, adding: false);

  Map<String, Object?> toJson() => {
        'created': created,
        if (gone > 0) 'gone': gone,
        if (there) ...{'at': at, 'title': title, 'note': note, 'label': label, 'a': a.toJson(), 'b': b.toJson()},
      };

  factory _Tape.fromJson(Object? json) {
    final j = json! as Map, created = j['created'] as int;
    if (created.abs() > _farthest) throw const FormatException('bad date');
    final gone = j['gone'] == null ? 0 : _time(j['gone']);
    if (j['a'] == null) return _Tape(created: created, gone: gone);
    final title = cleanText(j['title'] as String), note = cleanText(j['note'] as String, multiline: true);
    final label = j['label'] as int;
    if (title.length > maxTapeTitle || note.length > maxTapeNote || label < 0) throw const FormatException('bad mixtape');
    return _Tape(
        created: created, gone: gone, at: _time(j['at']), title: title, note: note, label: label, //
        a: _Side.fromJson(j['a']), b: _Side.fromJson(j['b']));
  }
}

class SharedState {
  const SharedState._(this._songs, this._liked, this._recent, this._tapes, this._settings);
  static const empty = SharedState._({}, {}, {}, {}, {});

  static const version = 1;
  static const maxRecent = 200;
  static const _mostSongs = 100000, _mostTapes = 20000;

  /// What is known about each song that is anywhere below.
  final Map<String, Track> _songs;
  final Map<String, Mark> _liked;

  /// When each song was last played. The oldest ones fall out.
  final Map<String, int> _recent;
  final Map<String, _Tape> _tapes;
  final Map<String, (int, Object)> _settings;

  bool get hasLiked => _liked.values.any(_on);
  bool get hasTapes => _tapes.values.any((t) => t.there);

  int get _last => [
        for (final m in _liked.values) m.abs(),
        ..._recent.values,
        for (final t in _tapes.values) max(t.gone, t.last),
        for (final s in _settings.values) s.$1,
      ].fold(0, max);

  static List<String> _latest(Map<String, Mark> marks) => [for (final e in marks.entries) if (_on(e.value)) e.key]
    ..sort((x, y) => marks[x] != marks[y] ? marks[y]! - marks[x]! : x.compareTo(y));

  SharedView get view {
    List<Track> tracks(List<String> ids) => [for (final id in ids) ?_songs[id]];
    return SharedView(
      liked: tracks(_latest(_liked)),
      recent: tracks(_latest(_recent)),
      tapes: [
        for (final MapEntry(key: id, value: t) in _tapes.entries)
          if (t.there)
            Mixtape(
              id: id,
              title: t.title,
              note: t.note,
              labelColor: t.label,
              createdAt: DateTime.fromMicrosecondsSinceEpoch(t.created),
              sideA: tracks(t.a.songs),
              sideB: tracks(t.b.songs),
            ),
      ],
      settings: {for (final e in _settings.entries) e.key: e.value.$2},
    );
  }

  SharedState merge(SharedState o) => SharedState._(
        _join(_songs, o._songs, _better),
        _join(_liked, o._liked, _later),
        _join(_recent, o._recent, max),
        _join(_tapes, o._tapes, (a, b) => a.merge(b)),
        _join(_settings, o._settings, (a, b) {
          if (a.$1 != b.$1) return a.$1 > b.$1 ? a : b;
          return jsonEncode(a.$2).compareTo(jsonEncode(b.$2)) >= 0 ? a : b;
        }),
      )._tidy;

  /// The same choice on every device: the one whose length is known, and otherwise simply always the same one.
  static Track _better(Track a, Track b) {
    if (a.duration != b.duration) return a.duration > b.duration ? a : b;
    return jsonEncode(trackToBackup(a)).compareTo(jsonEncode(trackToBackup(b))) >= 0 ? a : b;
  }

  SharedState get _tidy {
    final recent = _latest(_recent).take(maxRecent).toSet();
    final needed = {
      ...recent,
      for (final e in _liked.entries) if (_on(e.value)) e.key,
      for (final t in _tapes.values)
        if (t.there) ...[...t.a.songs, ...t.b.songs],
    };
    return SharedState._(
      {for (final e in _songs.entries) if (needed.contains(e.key)) e.key: e.value},
      _liked,
      {for (final e in _recent.entries) if (recent.contains(e.key)) e.key: e.value},
      _tapes,
      _settings,
    );
  }

  /// Takes in what the user has changed here since this state was made, which is all that is different in [now].
  ///
  /// With [adding], for a device that has just joined or whose library was damaged, nothing counts as deleted, and
  /// everything it has stays there.
  SharedState absorb(SharedView now, {required int clock, bool adding = false}) {
    // Room for the order of a list, which is one of times.
    final time = max(min(clock, _latestTime ~/ 10 * 9), _last + 1) + now.liked.length + now.recent.length;
    final here = {for (final t in now.tapes) t.id};
    final liked = {..._liked, ..._times(now.liked, _liked, time)};
    if (!adding) {
      final still = {for (final t in now.liked) t.id};
      for (final e in _liked.entries) {
        // A song this version knows nothing about is not one the user has removed.
        if (_on(e.value) && !still.contains(e.key) && _songs.containsKey(e.key)) liked[e.key] = -time;
      }
    }
    Mixtape known(Mixtape m) {
      // As [view] leaves them out as well, they would seem to be deleted.
      final t = _tapes[m.id];
      List<Track> all(List<Track> songs, _Side? s) => [
            ...songs,
            for (final id in s?.songs ?? const <String>[])
              if (!_songs.containsKey(id)) Track(id: id, title: '', artist: '', duration: Duration.zero),
          ];
      return m.copyWith(sideA: all(m.sideA, t?.a), sideB: all(m.sideB, t?.b));
    }

    return SharedState._(
      _join(_songs, {
        for (final t in [...now.liked, ...now.recent, for (final m in now.tapes) ...m.songs]) t.id: t,
      }, _better),
      liked,
      {..._recent, ..._times(now.recent, _recent, time)},
      {
        for (final e in _tapes.entries)
          e.key: adding || here.contains(e.key) || !e.value.there ? e.value : _Tape(created: e.value.created, gone: time),
        for (final m in now.tapes)
          m.id: switch (_tapes[m.id]) {
            final t? when t.there => t.absorb(known(m), time, adding: adding),
            final t => _Tape.begin(m, time, t?.gone ?? 0),
          },
      },
      {
        ..._settings,
        for (final e in now.settings.entries)
          if (_settings[e.key] case final had when had == null || !adding && had.$2 != e.value) e.key: (time, e.value),
      },
    )._tidy;
  }

  /// Times for [list], the newest first, that put its songs into this order. Those that have one in [known] keep it
  /// where it still fits.
  static Map<String, int> _times(List<Track> list, Map<String, Mark> known, int time) {
    final out = <String, int>{};
    // The first of all that come after each one, as [_latest] sorts them: whoever is above has to come before that.
    // Songs of the same time go by their id, and must not get a new one: that would be news to the other devices, and
    // theirs to this one, without end.
    final fits = List.filled(list.length, false);
    (int, String)? below;
    for (var i = list.length - 1; i >= 0; i--) {
      final id = list[i].id, had = known[id];
      if (!_on(had)) continue;
      if (below != null && (had! < below.$1 || had == below.$1 && id.compareTo(below.$2) > 0)) continue;
      fits[i] = true;
      below = (had!, id);
    }
    var above = time + 1;
    for (final (i, t) in list.indexed) {
      final had = known[t.id];
      if (fits[i]) {
        above = had!;
      } else if (i == 0 || above > time - i) {
        above = time - i;
      } else {
        // Among older ones, as after loading a backup. It has to be later than when it was taken away.
        above = max(above - 1, (had?.abs() ?? 0) + 1);
      }
      out[t.id] = above;
    }
    return out;
  }

  /// The same text for the same state, on every device.
  String encode() => jsonEncode({
        'app': 'phonl-sync',
        'version': version,
        'songs': _sorted({for (final e in _songs.entries) e.key: trackToBackup(e.value)}),
        'liked': _sorted(_liked),
        'recent': _sorted(_recent),
        'tapes': _sorted({for (final e in _tapes.entries) e.key: e.value.toJson()}),
        'settings': _sorted({for (final e in _settings.entries) e.key: [e.value.$1, e.value.$2]}),
      });

  /// Believes nothing: the text may be damaged, or not from this app. Throws [NewerCopy] or [FormatException].
  static SharedState decode(String text) {
    try {
      if (isDeep(text)) throw const FormatException('lists within lists');
      final j = jsonDecode(text) as Map;
      if (j['app'] != 'phonl-sync') throw const FormatException('not a copy');
      if ((j['version'] as int) > version) throw const NewerCopy();
      final songs = <String, Track>{};
      final all = j['songs'] as Map, tapes = j['tapes'] as Map, settings = j['settings'] as Map;
      if (all.length > _mostSongs || tapes.length > _mostTapes || settings.length > 200) throw const FormatException('too much');
      for (final MapEntry(:key, :value) in all.entries) {
        try {
          final t = foreignTrack(value);
          if (t.id == key && t.isKnown) songs[t.id] = t;
        } catch (_) {
          continue; // costs this song, not everything
        }
      }
      return SharedState._(
        songs,
        _marks(j['liked']),
        _marks(j['recent'], alwaysOn: true),
        {
          for (final e in tapes.entries)
            if ((e.key as String).isNotEmpty && e.key.length <= 64) e.key as String: _Tape.fromJson(e.value)._tidy,
        },
        {for (final e in settings.entries) e.key as String: _setting(e.key as String, e.value)},
      )._tidy;
    } on NewerCopy {
      rethrow;
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('damaged: ${e.runtimeType}');
    }
  }

  static (int, Object) _setting(String key, Object? json) {
    if (json case [final int at, final Object v]
        when key.length <= 100 && (v is bool || v is int || v is double && v.isFinite || v is String && v.length <= 100000)) {
      return (_time(at), v);
    }
    throw const FormatException('bad setting');
  }
}

/// Later than this the clock was wrong beyond help. Leaves room above it for whoever has to be later still.
const _latestTime = 4000000000000000, _farthest = 8000000000000000;

int _time(Object? json) {
  final t = json! as int;
  if (t < 0 || t > _latestTime) throw const FormatException('bad time');
  return t;
}

Map<String, Mark> _marks(Object? json, {bool alwaysOn = false}) {
  final j = json! as Map;
  if (j.length > SharedState._mostSongs) throw const FormatException('too much');
  final out = <String, Mark>{};
  for (final MapEntry(:key, :value) in j.entries) {
    if (!isTrackId(key as String) || key.length > 1000 || value is! int || value == 0 || value < 0 && alwaysOn) {
      throw const FormatException('bad mark');
    }
    out[key] = _time(value.abs()) * value.sign;
  }
  return out;
}

Map<String, Object?> _sorted(Map<String, Object?> m) => SplayTreeMap.of(m);

bool _same(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
