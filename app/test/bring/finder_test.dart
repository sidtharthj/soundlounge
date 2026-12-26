import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/bring/finder.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';

Track t(String id, [String title = 'Song', String artist = 'Marlo Finch']) =>
    Track(id: 'youtube:$id', title: title, artist: artist, duration: const Duration(minutes: 3));
WantedSong w(String title) => WantedSong(title: title, artist: 'Marlo Finch', duration: const Duration(minutes: 3));

class _Music implements MusicSource {
  final asked = <String>[];
  FutureOr<List<Track>> Function(String q)? answer;
  @override
  Future<List<Track>> search(String query, {int limit = 25}) async {
    asked.add(query);
    return await answer?.call(query) ?? [t(query.replaceAll(' ', '_'), query)];
  }

  @override
  Future<({String title, List<Track> tracks})> openLink(String link) => throw UnimplementedError();

  @override
  Future<Track> video(String id) async {
    asked.add(id);
    return (await answer?.call(id) ?? [t(id)]).first;
  }

  @override
  bool ownsLink(Uri uri) => true;
  @override
  Future<List<Track>> related(Track seed) async => const [];
  @override
  void close() {}
}

class _Official implements SongLookup {
  final asked = <Object>[];
  AppFailure? failure;
  @override
  bool canLook = true;
  @override
  Future<List<Track>> look(String words) async {
    asked.add(words);
    if (failure case final f?) {
      canLook = false;
      throw f;
    }
    return [t(words.replaceAll(' ', '_'), words)];
  }

  @override
  Future<Map<String, Track>> videos(Set<String> ids) async {
    asked.add(ids.length);
    return {for (final id in ids) if (!id.startsWith('private')) id: t(id)};
  }
}

const _none = (search: Duration.zero, video: Duration.zero, official: Duration.zero);

/// Until it stops.
Future<void> rest(SongFinder f) async {
  for (var i = 0; i < 500 && f.working; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  await Future<void>.delayed(Duration.zero);
}

Future<void> run(SongFinder f) {
  f.start();
  return rest(f);
}

void main() {
  late _Music music;
  setUp(() => music = _Music());
  SongFinder make(List<WantedSong> songs, {SongLookup? lookup}) =>
      SongFinder(WantedList(title: 'Road trip', songs: songs, leftOut: 2), music, lookup: lookup, paces: _none);

  test('looks for one after the other and keeps the order', () async {
    var open = 0;
    music.answer = (q) async {
      expect(++open, 1);
      await Future<void>.delayed(Duration.zero);
      open--;
      return [t(q, q)];
    };
    final f = make([w('One'), WantedSong(title: 'Known', track: t('known')), const WantedSong(videoId: 'abcdefghijk'), w('Two')]);
    expect(f.done, 1);
    await run(f);
    expect(f.finished, isTrue);
    expect(f.trouble, isNull);
    expect(music.asked, ['Marlo Finch One', 'abcdefghijk', 'Marlo Finch Two']);
    expect(f.songs.length, 4);
    expect(f.songs[1].id, 'youtube:known');
  });

  test('a playlist that is known completely needs no search', () async {
    final f = make([WantedSong(track: t('a')), WantedSong(track: t('b'))]);
    expect(f.finished, isTrue);
    await run(f);
    expect(music.asked, isEmpty);
    expect(f.songs.length, 2);
  });

  test('a refusal stops at once and asks nothing more until told to', () async {
    music.answer = (q) => q.endsWith('Two')
        ? throw const AppFailure(FailureKind.needsVerification, 'YouTube wants a check.')
        : [t(q, q)];
    final f = make([w('One'), w('Two'), w('Three')]);
    await run(f);
    expect(f.working, isFalse);
    expect((f.trouble! as AppFailure).kind, FailureKind.needsVerification);
    expect(music.asked.length, 2);
    expect(f.done, 1);
    music.answer = null;
    await run(f);
    expect(f.finished, isTrue);
    expect(f.trouble, isNull);
    expect(f.songs.length, 3);
  });

  test('private videos are passed over, but not for ever', () async {
    music.answer = (q) => q.contains('private')
        ? throw const AppFailure(FailureKind.unavailable, 'It is private.')
        : [t(q)];
    WantedSong v(String id) => WantedSong(videoId: id);
    final f = make([v('private_001'), v('ok_00000001'), v('private_002'), v('private_003'), v('ok_00000002')]);
    await run(f);
    expect(f.finished, isTrue);
    expect(f.where(SongState.missing), [0, 2, 3]);

    final g = make([for (var i = 0; i < 20; i++) v('private_0$i')]);
    await run(g);
    expect(g.trouble, isNotNull);
    expect(g.done, 9);
  });

  test('no connection and server trouble stop it', () async {
    for (final e in const [
      AppFailure(FailureKind.offline, 'No connection.'),
      AppFailure(FailureKind.rateLimited, 'Too many.', 429),
      AppFailure(FailureKind.unavailable, 'Trouble.', 503),
    ]) {
      music.asked.clear();
      music.answer = (_) => throw e;
      final f = make([w('One'), w('Two')]);
      await run(f);
      expect(f.trouble, e);
      expect(music.asked.length, 1);
    }
  });

  test('stopping drops the answer that was on its way, and going on asks again', () async {
    final hold = Completer<List<Track>>();
    music.answer = (_) => hold.future;
    final f = make([w('One')]);
    f.start();
    f.stop();
    expect(f.working, isFalse);
    hold.complete([t('late', 'One')]);
    await rest(f);
    expect(f.done, 0);
    await run(f);
    expect(f.finished, isTrue);
  });

  test('the user can choose, accept and leave out, also while it runs', () async {
    final hold = Completer<List<Track>>();
    music.answer = (q) => q.endsWith('One') ? hold.future : [t(q, 'Two (Remix)')];
    final f = make([w('One'), w('Two')]);
    f.start();
    f.choose(0, t('mine'));
    hold.complete([t('found', 'One')]);
    await rest(f);
    expect(f.songs.first.id, 'youtube:mine');
    expect(f.finished, isTrue);
    expect(f.stateOf(1), SongState.unsure);
    f.accept(1);
    expect(f.stateOf(1), SongState.found);
    f.drop(1);
    expect(f.stateOf(1), SongState.dropped);
    expect(f.songs.length, 1);
    f.choose(1, t('again'));
    expect(f.songs.length, 2);
  });

  test('with an account the official search is used, and videos come many at once', () async {
    final o = _Official();
    final f = make([
      w('One'),
      for (var i = 0; i < 60; i++) WantedSong(videoId: 'video_${'$i'.padLeft(5, '0')}'),
      const WantedSong(videoId: 'private_001'),
      w('Two'),
    ], lookup: o);
    await run(f);
    expect(o.asked, ['Marlo Finch One', 50, 11, 'Marlo Finch Two']);
    expect(music.asked, isEmpty);
    expect(f.songs.length, 62);
    expect(f.where(SongState.missing), [61]);
  });

  test('when its searches are used up it stops, and goes on the slow way only when told to', () async {
    final o = _Official()..failure = const AppFailure(FailureKind.rateLimited, 'Used up.', 403);
    final f = make([w('One'), w('Two')], lookup: o);
    await run(f);
    expect((f.trouble! as AppFailure).message, 'Used up.');
    expect((f.done, f.official, music.asked.length), (0, false, 0));
    await run(f);
    expect((f.finished, music.asked.length, o.asked.length), (true, 2, 1));
  });

  test('YouTube is asked no faster than a person would', () {
    expect(SongFinder.usual.search, greaterThanOrEqualTo(const Duration(seconds: 5)));
    final f = SongFinder(WantedList(title: '', songs: [for (var i = 0; i < 100; i++) w('$i')]), music);
    expect(f.left, const Duration(minutes: 15));
  });

  test('is the same again after closing the app', () async {
    music.answer = (q) => switch (q) {
          'Marlo Finch One' => [t('1', 'One')],
          'Marlo Finch Two' => [t('2', 'Two (Remix)'), t('3', 'Two live')],
          'Marlo Finch Four' => [t('4', 'Four')],
          'Marlo Finch Five' => throw const AppFailure(FailureKind.rateLimited, 'Enough.'),
          _ => const <Track>[],
        };
    final f = make([w('One'), w('Two'), w('Three'), w('Four'), w('Five'), const WantedSong(videoId: 'abcdefghijk')]);
    await run(f);
    f.drop(3);
    final g = SongFinder.fromJson((jsonDecode(jsonEncode(f.toJson())) as Map).cast(), music, paces: _none);
    expect((g.list.title, g.list.leftOut, g.done, g.working), ('Road trip', 2, 4, false));
    expect([for (var i = 0; i < 6; i++) g.stateOf(i)], [for (var i = 0; i < 6; i++) f.stateOf(i)]);
    expect(g.matchOf(1)!.others.length, 2);
    music.answer = null;
    await run(g);
    expect(g.finished, isTrue);
    expect([for (final s in g.songs) s.id], ['youtube:1', 'youtube:2', 'youtube:Marlo_Finch_Five', 'youtube:abcdefghijk']);
    expect(() => SongFinder.fromJson(const {'songs': 3}, music), throwsA(anything));
  });

  test('one bad answer to a search costs nothing, two in a row the song, and three songs the search', () async {
    final times = <String, int>{};
    music.answer = (q) {
      final n = times[q] = (times[q] ?? 0) + 1;
      if (q.endsWith('Odd') && n == 1) throw const AppFailure(FailureKind.unknown, 'Unreadable.');
      if (q.endsWith('Empty') && n == 1) return const [];
      if (q.contains('Bad')) throw const AppFailure(FailureKind.unknown, 'Unreadable.');
      return [t(q, q)];
    };
    final f = make([w('Odd'), w('Empty'), w('Bad 1'), w('One')]);
    await run(f);
    expect(f.finished, isTrue);
    expect(f.where(SongState.missing), [2]);
    expect(times.values.toList(), [2, 2, 2, 1]);

    final g = make([for (var i = 0; i < 5; i++) w('Bad $i')]);
    await run(g);
    expect((g.done, g.finished), (2, false));
    expect(g.trouble, isNotNull);
  });

  test('two entries that are one song count once, and leaving out can be undone', () async {
    music.answer = (_) => [t('same', 'One')];
    final f = make([w('One'), w('One (Live)')]);
    await run(f);
    expect((f.songs.length, f.doubles), (1, 1));
    f.drop(0);
    expect((f.songs.length, f.doubles, f.where(SongState.dropped).length), (1, 0, 1));
    f.accept(0);
    expect(f.where(SongState.dropped), isEmpty);
  });

  test('closing while it works says nothing more', () async {
    final hold = Completer<List<Track>>();
    music.answer = (_) => hold.future;
    final f = make([w('One')]);
    f.start();
    f.dispose();
    hold.complete([t('a', 'One')]);
    await rest(f);
  });
}
