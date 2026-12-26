import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/sync/shared_state.dart';

Track yt(int n, {int seconds = 200}) =>
    Track(id: 'youtube:${'$n'.padLeft(11, '0')}', title: 'Song $n', artist: 'Band', duration: Duration(seconds: seconds));
Mixtape tape(String id, {List<Track> a = const [], List<Track> b = const [], String title = 'Mix', String note = '', int label = 0}) =>
    Mixtape(id: id, title: title, note: note, labelColor: label, createdAt: DateTime(2026, 5), sideA: a, sideB: b);

/// One device: what its library shows and what it has agreed on.
class Device {
  Device(this.clock);
  int clock;
  SharedState state = SharedState.empty;
  bool joined = false;
  List<Track> liked = [], recent = [];
  List<Mixtape> tapes = [];
  Map<String, Object> settings = {};

  SharedView get view => SharedView(liked: liked, recent: recent, tapes: tapes, settings: settings);

  void sync(Iterable<SharedState> others) {
    final theirs = others.fold(SharedState.empty, (a, b) => a.merge(SharedState.decode(b.encode())));
    state = joined
        ? state.absorb(view, clock: clock).merge(theirs)
        : state.merge(theirs).absorb(view, clock: clock, adding: true);
    joined = true;
    final v = state.view;
    liked = v.liked;
    recent = v.recent;
    tapes = v.tapes;
    settings = {...settings, ...v.settings};
  }

  Mixtape get(String id) => tapes.firstWhere((t) => t.id == id);
  void put(Mixtape m) => tapes = [for (final t in tapes) t.id == m.id ? m : t];
}

String look(SharedView v) => jsonEncode({
      'liked': [for (final t in v.liked) t.id],
      'recent': [for (final t in v.recent) t.id],
      'tapes': {
        for (final t in [...v.tapes]..sort((a, b) => a.id.compareTo(b.id)))
          t.id: [t.title, t.note, t.labelColor, [for (final s in t.sideA) s.id], [for (final s in t.sideB) s.id]],
      },
      'settings': {for (final k in v.settings.keys.toList()..sort()) k: v.settings[k]},
    });

List<int> ids(List<Track> l) => [for (final t in l) int.parse(t.nativeId)];

void main() {
  late Device pc, phone;
  void both() {
    pc.sync([phone.state]);
    phone.sync([pc.state]);
    pc.sync([phone.state]);
  }

  setUp(() {
    pc = Device(1000);
    phone = Device(5000);
  });

  test('the first time everything of both comes together, and nothing goes', () {
    pc
      ..liked = [yt(1), yt(2)]
      ..tapes = [tape('x', a: [yt(1)]), tape('y')]
      ..settings = {'skin': 1};
    phone
      ..liked = [yt(3), yt(2)]
      ..tapes = [tape('z', b: [yt(9)])]
      ..settings = {'pixelArt': false, 'skin': 2};
    both();
    expect(ids(pc.liked).toSet(), {1, 2, 3});
    expect(pc.tapes.map((t) => t.id).toSet(), {'x', 'y', 'z'});
    expect(look(pc.view), look(phone.view));
    expect(pc.settings, {'skin': 1, 'pixelArt': false}, reason: 'the first device that joined wins');
  });

  test('likes keep their order, also through a backup of older ones', () {
    pc.liked = [yt(5), yt(4), yt(3)];
    both();
    expect(ids(phone.liked), [5, 4, 3]);
    phone.liked = [yt(6), ...phone.liked, yt(1), yt(2)];
    both();
    expect(ids(pc.liked), [6, 5, 4, 3, 1, 2]);
  });

  test('taking a like back counts everywhere, and so does giving it again', () {
    pc.liked = [yt(1), yt(2)];
    both();
    phone.liked = [yt(2)];
    both();
    expect(ids(pc.liked), [2]);
    pc.liked = [yt(1), yt(2)];
    both();
    expect(ids(phone.liked), [1, 2]);
  });

  test('songs put on the same side on two devices are both there', () {
    pc.tapes = [tape('m', a: [yt(1), yt(2)])];
    both();
    pc.put(pc.get('m').copyWith(sideA: [yt(1), yt(2), yt(3)]));
    phone.put(phone.get('m').copyWith(sideA: [yt(2), yt(4)], title: 'Renamed'));
    both();
    for (final d in [pc, phone]) {
      expect(ids(d.get('m').sideA).toSet(), {2, 3, 4});
      expect(d.get('m').title, 'Renamed');
    }
    expect(look(pc.view), look(phone.view));
  });

  test('a new order arrives, and a song that changes sides is on one only', () {
    pc.tapes = [tape('m', a: [yt(1), yt(2), yt(3)])];
    both();
    phone.put(phone.get('m').copyWith(sideA: [yt(3), yt(1)], sideB: [yt(2)]));
    both();
    expect([ids(pc.get('m').sideA), ids(pc.get('m').sideB)], [[3, 1], [2]]);
  });

  test('a deleted mixtape goes everywhere, unless somebody still worked on it', () {
    pc.tapes = [tape('gone', a: [yt(1)]), tape('kept', a: [yt(2)])];
    both();
    pc.tapes = [];
    phone.clock = 9000000;
    phone.put(phone.get('kept').copyWith(sideA: [yt(2), yt(7)]));
    both();
    expect(pc.tapes.map((t) => t.id), ['kept']);
    expect(ids(pc.get('kept').sideA), [2, 7]);
    expect(look(pc.view), look(phone.view));
  });

  test('a device whose clock is years behind is still heard', () {
    phone.clock = DateTime(2026).microsecondsSinceEpoch;
    phone.tapes = [tape('m', title: 'Old')];
    both();
    pc.clock = 5;
    pc.put(pc.get('m').copyWith(title: 'New'));
    both();
    expect(phone.get('m').title, 'New');
  });

  test('a device that lost its library brings nothing down with it', () {
    pc
      ..liked = [yt(1)]
      ..tapes = [tape('m', a: [yt(1)])];
    both();
    phone
      ..liked = []
      ..tapes = []
      ..joined = false;
    both();
    expect([ids(pc.liked), pc.tapes.length, phone.tapes.length], [[1], 1, 1]);
  });

  test('recent songs of both are mixed by when they were played, at most 200', () {
    pc.recent = [for (var i = 150; i > 0; i--) yt(i)];
    both();
    phone.clock = 100000;
    phone.recent = [for (var i = 300; i > 160; i--) yt(i), ...phone.recent];
    both();
    pc.clock = 200000;
    pc.recent = [yt(5), ...pc.recent.where((t) => t != yt(5))];
    both();
    expect(phone.recent.length, 200);
    expect(ids(phone.recent).take(3), [5, 300, 299]);
    expect(look(pc.view), look(phone.view));
  });

  test('a length found on one device is known on the other', () {
    pc.liked = [yt(1, seconds: 0)];
    both();
    phone.liked = [yt(1, seconds: 212)];
    both();
    expect(pc.liked.single.duration, const Duration(seconds: 212));
  });

  test('nothing new means the very same text', () {
    pc
      ..liked = [yt(1), yt(2)]
      ..tapes = [tape('m', a: [yt(1)], b: [yt(2)])]
      ..recent = [yt(2)];
    both();
    final before = pc.state.encode();
    pc.clock += 1000000;
    both();
    expect((pc.state.encode(), phone.state.encode()), (before, before));
  });

  test('where a file is stays on its device', () {
    pc.tapes = [
      tape('m', a: [const Track(id: 'file:abc', title: 'Own', artist: 'Me', duration: Duration.zero, link: r'C:\Users\me\own.mp3')])
    ];
    both();
    expect(pc.state.encode(), isNot(contains('Users')));
    expect(phone.get('m').sideA.single.link, null);
  });

  test('damaged and foreign texts are refused, newer ones by name, and one bad song costs only itself', () {
    pc
      ..liked = [yt(1), yt(2)]
      ..tapes = [tape('m', a: [yt(1)])];
    pc.sync([]);
    final good = jsonDecode(pc.state.encode()) as Map<String, Object?>;
    String but(void Function(Map<String, Object?> j) change) {
      final j = jsonDecode(jsonEncode(good)) as Map<String, Object?>;
      change(j);
      return jsonEncode(j);
    }

    for (final bad in [
      '', '[]', '{}', 'null', '[' * 100000,
      but((j) => j['app'] = 'other'),
      but((j) => j.remove('songs')),
      but((j) => j['liked'] = {'youtube:00000000001': 'x'}),
      but((j) => j['liked'] = {'youtube:00000000001': 9000000000000000}),
      but((j) => j['liked'] = {'no colon': 5}),
      but((j) => (j['tapes']! as Map)['m'] = {'created': 'x'}),
      but((j) => ((j['tapes']! as Map)['m'] as Map)['title'] = 'x' * 500),
      but((j) => (((j['tapes']! as Map)['m'] as Map)['a'] as Map)['order'] = ['youtube:00000000009']),
      but((j) => j['settings'] = {'skin': [5, <Object>[]]}),
      but((j) => j['settings'] = {'skin': 5}),
    ]) {
      expect(() => SharedState.decode(bad), throwsFormatException, reason: bad.length > 200 ? '${bad.length} long' : bad);
    }
    expect(() => SharedState.decode(but((j) => j['version'] = 2)), throwsA(isA<NewerCopy>()));

    final odd = SharedState.decode(but((j) => (j['songs']! as Map)['youtube:00000000001'] = {'id': 'youtube:<script>'}));
    expect(ids(odd.view.liked), [2]);
    // And not knowing it is not the same as the user taking it away.
    phone.sync([odd]);
    phone.clock = 99999;
    phone.sync([]);
    pc.sync([phone.state]);
    expect(ids(pc.liked), [1, 2]);
    expect(ids(pc.get('m').sideA), [1]);
  });

  test('covers and pages from a copy are made anew, so no address in it is ever asked', () {
    pc.liked = [Track(id: yt(1).id, title: 'A', artist: 'B', duration: Duration.zero, artUrl: 'https://evil.example/x', link: 'https://evil.example/y')];
    pc.sync([]);
    final t = SharedState.decode(pc.state.encode()).view.liked.single;
    expect('${t.artUrl} ${t.link}', isNot(contains('evil')));
  });

  /// Devices that change things at random and meet at random have to end up the same, without losing anything that
  /// nobody took away.
  test('whatever happens, all devices end up the same', () {
    for (var seed = 0; seed < 400; seed++) {
      final r = Random(seed);
      final all = [for (var i = 0; i < 2 + r.nextInt(3); i++) Device(1 + r.nextInt(1 << 30))];
      // What each one has left behind, which the others may see late.
      final cloud = List.filled(all.length, SharedState.empty);
      final removed = <String>{}, deleted = <String>{}, unliked = <int>{}, liked = <int>{}, put = <String>{};
      for (var step = 0; step < 60; step++) {
        final who = r.nextInt(all.length), d = all[who]..clock += r.nextInt(1 << 20);
        final song = yt(r.nextInt(25)), id = 'tape${r.nextInt(5)}';
        final there = d.tapes.any((t) => t.id == id), side = TapeSide.values[r.nextInt(2)];
        final key = '$id ${side.name} ${song.id}';
        switch (r.nextInt(10)) {
          case 0 || 1:
            if (d.liked.contains(song)) {
              d.liked = [...d.liked]..remove(song);
              unliked.add(int.parse(song.nativeId));
            } else {
              d.liked = [song, ...d.liked];
              liked.add(int.parse(song.nativeId));
            }
          case 2:
            d.recent = [song, ...d.recent.where((t) => t != song)];
          case 3 || 4 || 5:
            if (!there) {
              d.tapes = [...d.tapes, tape(id)];
            } else {
              final now = d.get(id).side(side);
              if (now.contains(song)) {
                d.put(d.get(id).withSide(side, [...now]..remove(song)));
                removed.add(key);
              } else {
                d.put(d.get(id).withSide(side, [...now]..insert(r.nextInt(now.length + 1), song)));
                put.add(key);
              }
            }
          case 6:
            if (there) d.put(d.get(id).copyWith(title: 'T$step', labelColor: r.nextInt(6)));
          case 7:
            if (there && r.nextInt(3) == 0) {
              d.tapes = [...d.tapes]..removeWhere((t) => t.id == id);
              deleted.add(id);
            } else {
              d.settings = {...d.settings, 'skin': r.nextInt(5)};
            }
          default:
            d.sync([for (var i = 0; i < all.length; i++) if (i != who && r.nextBool()) cloud[i]]);
            cloud[who] = d.state;
        }
      }
      for (var round = 0; round < 3; round++) {
        for (final (i, d) in all.indexed) {
          d.sync([for (var j = 0; j < all.length; j++) if (j != i) cloud[j]]);
          cloud[i] = d.state;
        }
      }
      expect({for (final d in all) look(d.view)}, hasLength(1), reason: 'seed $seed');
      expect({for (final d in all) d.state.encode()}, hasLength(1), reason: 'seed $seed');
      final end = all.first;
      expect(ids(end.liked).toSet(), containsAll(liked.difference(unliked)), reason: 'seed $seed');
      for (final key in put.difference(removed)) {
        final [id, side, song] = key.split(' ');
        if (deleted.contains(id)) continue;
        expect([for (final t in end.get(id).side(TapeSide.values.byName(side))) t.id], contains(song), reason: 'seed $seed');
      }
    }
  });
}
