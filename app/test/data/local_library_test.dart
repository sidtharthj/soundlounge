import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phonl/core/models.dart';
import 'package:phonl/data/json_store.dart';
import 'package:phonl/data/local_library.dart';

import 'fakes.dart';

Matcher failure(FailureKind kind) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', kind)
    .having((f) => f.message, 'message', allOf(isNotEmpty, endsWith('.'))));

void main() {
  late Directory root, dir;
  final opened = <LocalLibrary>[];

  Future<LocalLibrary> open() async {
    final l = await LocalLibrary.open(dir: dir);
    opened.add(l);
    return l;
  }

  File doc(String name) => File(p.join(dir.path, name));
  List<String> names([String sub = '']) =>
      Directory(p.join(dir.path, sub)).listSync().whereType<File>().map((f) => p.basename(f.path)).toList()..sort();

  setUp(() {
    root = Directory.systemTemp.createTempSync('library');
    dir = Directory(p.join(root.path, 'data'));
  });
  tearDown(() async {
    for (final l in opened) {
      await l.close();
    }
    opened.clear();
    root.deleteSync(recursive: true);
  });

  test('removing a file deletes only a copy made by the app', () async {
    final l = await open();
    final mine = File(p.join(root.path, 'mine.mp3'))..writeAsBytesSync([1, 2, 3]);
    final copy = File(p.join(root.path, LocalLibrary.importedFolder, 'copy.mp3'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([4, 5, 6]);
    expect(await l.addFiles([mine.path, copy.path]), 2);
    for (final t in [...l.files]) {
      await l.removeFile(t.id);
    }
    expect((mine.existsSync(), copy.existsSync()), (true, false));
  });

  group('storage', () {
    test('everything is there after reopening', () async {
      var l = await open();
      var calls = 0;
      l.addListener(() => calls++);
      await l.toggleLike(track('youtube:00000000001'));
      await l.toggleLike(track('youtube:00000000002'));
      await l.toggleLike(track('youtube:00000000003'));
      await l.toggleLike(track('youtube:00000000002'));
      await l.addRecent(track('youtube:00000000009'));
      await l.setSetting('volume', 0.5);
      final m = await l.createMixtape(title: 'Mix', labelColor: 2, note: 'hi\nyou');
      expect(calls, 7);
      await l.close();

      l = await open();
      expect(l.liked.map((t) => t.id), ['youtube:00000000003', 'youtube:00000000001']);
      expect(l.isLiked('youtube:00000000001'), isTrue);
      expect(l.isLiked('youtube:00000000002'), isFalse);
      expect(l.recent.single.title, 'Song youtube:00000000009');
      expect(l.setting('volume', 1.0), 0.5);
      final back = l.mixtape(m.id)!;
      expect([back.title, back.labelColor, back.note, back.createdAt], ['Mix', 2, 'hi\nyou', m.createdAt]);
    });

    test('recent is unique, newest first and at most 200', () async {
      final l = await open();
      await Future.wait([for (var i = 0; i < 205; i++) l.addRecent(track('youtube:$i'))]);
      await l.addRecent(track('youtube:100'));
      expect(l.recent, hasLength(200));
      expect(l.recent.take(2).map((t) => t.id), ['youtube:100', 'youtube:204']);
    });

    test('the switches of earlier versions become levels, from a file and from a backup', () async {
      const parts = ['level_wheel', 'level_press', 'level_volume', 'level_scroll', 'level_key', 'level_tape'];
      List<int> levels(LocalLibrary l) => [for (final p in parts) l.setting(p, -1)];
      dir.createSync(recursive: true);
      for (final (old, now) in [
        ('"click":false,"tapeSound":false,"level_press":4', [0, 0, 0, 0, 0, 0]),
        ('"click":true,"tapeSound":true,"level_press":4', [6, 4, 6, 6, 6, -1]),
        ('"level_press":4', [-1, 4, -1, -1, -1, -1]),
      ]) {
        doc('settings.json').writeAsStringSync('{"version":1,"items":{$old}}');
        for (var i = 0; i < 2; i++) {
          final l = await open();
          expect([...levels(l), l.setting('click', 'none'), l.setting('tapeSound', 'none')], [...now, 'none', 'none']);
          await l.close();
        }
      }
      dir.deleteSync(recursive: true);
      final l = await open(), j = jsonDecode(l.exportBackup()) as Map<String, dynamic>;
      j['settings'] = {'click': false, 'level_key': 9};
      await l.setSetting('level_wheel', 3);
      await l.importBackup(jsonEncode(j));
      expect([...levels(l), l.setting('click', 'none')], [3, 0, 0, 0, 0, -1, 'none']);
    });

    test('settings check types', () async {
      final l = await open();
      await l.setSetting('volume', 1);
      await l.setSetting('haptics', false);
      expect(l.setting('volume', 0.3), 1.0);
      expect(l.setting('haptics', true), isFalse);
      expect(l.setting('haptics', 7), 7);
      expect(l.setting('none', 'x'), 'x');
      await expectLater(l.setSetting('volume', double.nan), failure(FailureKind.storage));
      await expectLater(l.setSetting('volume', [1]), failure(FailureKind.storage));
    });

    test('saves made together share one write and never overlap', () async {
      var state = 0, snapshots = 0;
      dir.createSync();
      final store = JsonStore(dir, 'x', () {
        snapshots++;
        return [state];
      }, isValid: (x) => x is List);
      final saves = <Future<void>>[];
      for (; state < 500; state++) {
        saves.add(store.save());
      }
      await Future.wait(saves);
      expect(snapshots, 1);
      final first = store.save();
      await Future<void>.delayed(Duration.zero);
      state = 501;
      final second = store.save();
      await Future.wait([first, second]);
      expect((await store.load()).items, [501]);
    });

    test('a failed save is reported and written by the next flush', () async {
      final l = await open();
      await l.toggleLike(track('youtube:00000000001'));
      // A directory in the way of the temporary file makes writing impossible.
      final block = Directory(p.join(dir.path, 'liked.json.tmp'))..createSync();
      await expectLater(l.toggleLike(track('youtube:00000000002')), failure(FailureKind.storage));
      expect(l.liked, hasLength(2));
      block.deleteSync();
      await l.flush();
      expect(jsonDecode(doc('liked.json').readAsStringSync())['items'], hasLength(2));
    });

    group('after a crash', () {
      setUp(() async {
        final l = await open();
        await l.toggleLike(track('youtube:00000000001'));
        await l.toggleLike(track('youtube:00000000002'));
        await l.setSetting('skin', 3);
        await l.close();
      });

      test('while writing the temporary file', () async {
        doc('liked.json.tmp').writeAsStringSync('{"version":1,"ite');
        final l = await open();
        expect(l.liked, hasLength(2));
        await l.toggleLike(track('youtube:00000000003'));
        expect(names(), isNot(contains('liked.json.tmp')));
      });

      test('between the two renames the newer file wins', () async {
        doc('liked.json').renameSync(doc('liked.json.tmp').path);
        final l = await open();
        expect(l.liked, hasLength(2));
        await l.close();
        expect(doc('liked.json').existsSync(), isTrue);
        expect((await open()).liked, hasLength(2));
      });

      test('with only the backup left', () async {
        doc('liked.json').deleteSync();
        for (var i = 0; i < 2; i++) {
          final l = await open();
          expect(l.liked, hasLength(1), reason: 'the repaired file holds it too');
          await l.close();
        }
      });

      test('a file another program holds is waited for, and never replaced', () async {
        final held = await doc('liked.json').open(mode: FileMode.append);
        await held.lock(FileLock.exclusive);
        final before = names();
        await expectLater(open(), failure(FailureKind.storage));
        expect(names(), before, reason: 'nothing is set aside');
        Timer(const Duration(milliseconds: 150), held.closeSync);
        expect((await open()).liked, isNotEmpty);
      }, testOn: 'windows');

      test('a corrupt file falls back to its backup and is kept', () async {
        doc('liked.json').writeAsStringSync('{"version":1,"items":[garb');
        final l = await open();
        expect(l.liked.single.id, 'youtube:00000000001');
        expect(l.setting('skin', 0), 3);
        final kept = names().where((n) => n.startsWith('liked.corrupt-')).single;
        expect(doc(kept).readAsStringSync(), contains('garb'));
      });

      test('corrupt everywhere starts that collection empty and usable', () async {
        doc('liked.json').writeAsBytesSync([0, 255, 254, 1]);
        doc('liked.json.bak').writeAsStringSync('[]');
        var l = await open();
        expect(l.liked, isEmpty);
        expect(l.setting('skin', 0), 3);
        expect(names().where((n) => n.startsWith('liked.corrupt-')), hasLength(2));
        await l.toggleLike(track('youtube:00000000005'));
        await l.close();
        l = await open();
        expect(l.liked.single.id, 'youtube:00000000005');
      });

      test('one bad entry costs only itself, and a newer version is kept aside', () async {
        final j = jsonDecode(doc('liked.json').readAsStringSync()) as Map;
        (j['items'] as List).insert(1, {'id': 5});
        doc('liked.json').writeAsStringSync(jsonEncode(j));
        doc('settings.json').writeAsStringSync('{"version":2,"items":{"skin":9}}');
        final l = await open();
        expect(l.liked, hasLength(2));
        expect(l.setting('skin', 0), 0);
        expect(names().where((n) => n.contains('.corrupt-')), hasLength(2));
        await l.close();
        await open();
        expect(names().where((n) => n.contains('.corrupt-')), hasLength(2), reason: 'repaired once');
      });
    });

    test('a folder that cannot be used is reported', () async {
      File(dir.path).writeAsStringSync('in the way');
      await expectLater(open(), failure(FailureKind.storage));
    });
  });

  group('mixtapes', () {
    test('a side takes any number of songs, of any length, known or not', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      expect(await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000001', seconds: 9000)), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000002', seconds: 0)), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.a, track('file:x', seconds: 0)), isTrue);
      final back = l.mixtape(m.id)!;
      expect(back.sideA.map((t) => t.id), ['youtube:00000000001', 'youtube:00000000002', 'file:x']);
      expect(back.length(TapeSide.a), const Duration(seconds: 9000));
      expect(back.sideB, isEmpty);
    });

    test('once per side, both sides allowed, and a mixtape that is gone takes nothing', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final t = track('youtube:00000000001');
      expect(await l.addToMixtape(m.id, TapeSide.a, t), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.a, t), isFalse);
      expect(await l.addToMixtape(m.id, TapeSide.b, t), isTrue);
      expect(l.mixtape(m.id)!.songs, [t, t]);
      await l.deleteMixtape(m.id);
      await l.deleteMixtape('gone');
      expect(await l.addToMixtape(m.id, TapeSide.b, track('youtube:00000000002')), isFalse);
      expect(l.mixtapes, isEmpty);
    });

    test('songs added at the same moment all arrive, each once and in order', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Long');
      final added = await Future.wait([
        for (var i = 0; i < 1000; i++) l.addToMixtape(m.id, TapeSide.b, track('youtube:${i % 500}', seconds: 9000)),
      ]);
      expect(added.where((x) => x), hasLength(500));
      expect(l.mixtape(m.id)!.sideB.map((t) => t.id), [for (var i = 0; i < 500; i++) 'youtube:$i']);
    });

    test('made with songs, they go over both sides in order, each once', () async {
      var l = await open();
      final songs = [for (var i = 0; i < 4; i++) track('youtube:0000000000$i')];
      final m = await l.createMixtape(title: 'Mix', songs: [...songs, songs.first]);
      songs.clear();
      await l.close();
      l = await open();
      final back = l.mixtape(m.id)!;
      expect(back.sideA.map((t) => t.id), ['youtube:00000000000', 'youtube:00000000001']);
      expect(back.sideB.map((t) => t.id), ['youtube:00000000002', 'youtube:00000000003']);
    });

    test('the name is trimmed, cleaned and cut between two characters', () async {
      final l = await open();
      Future<String> name(String title) async => (await l.createMixtape(title: title)).title;
      expect(await name(' Für 🎧 '), 'Für 🎧');
      expect(await name(' \n '), 'Untitled mixtape');
      expect(await name('a\nb\u202e'), 'a b');
      expect(await name('x' * 120), 'x' * 120);
      expect(await name('x' * 500), 'x' * 120);
      expect(await name('${'x' * 119}🎧 and more'), 'x' * 119);
      expect(await name('${'x' * 113}👨‍👩‍👧‍👦'), 'x' * 113, reason: 'a family is one character');
      expect(await name('${'x' * 119} and more'), 'x' * 119);
    });

    test('several thousand songs are saved quickly', () async {
      final l = await open();
      final songs = [for (var i = 0; i < 10000; i++) track('youtube:$i')];
      final m = await l.createMixtape(title: 'Huge', songs: songs);
      final watch = Stopwatch()..start();
      for (var i = 0; i < 10; i++) {
        await l.addToMixtape(m.id, TapeSide.a, track('youtube:more$i'));
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(l.mixtape(m.id)!.songs, hasLength(10010));
    });

    test('saving refuses broken mixtapes and changes nothing', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final bad = [
        m.copyWith(sideB: [track('youtube:00000000001'), track('youtube:00000000001')]),
        m.copyWith(title: 'x' * 121),
        m.copyWith(note: 'x' * 1001),
        m.copyWith(labelColor: -1),
        Mixtape(id: '', title: 'Odd', createdAt: DateTime(2026)),
      ];
      for (final b in bad) {
        await expectLater(l.saveMixtape(b), failure(FailureKind.storage));
      }
      expect(l.mixtapes.single, same(l.mixtape(m.id)));
      expect(l.mixtapes.single.isEmpty, isTrue);
    });

    test('renamed, reordered, deleted, and there after reopening', () async {
      var l = await open();
      var calls = 0;
      l.addListener(() => calls++);
      final a = await l.createMixtape(title: 'First', songs: [track('youtube:00000000001'), track('file:x')]);
      final b = await l.createMixtape(title: 'B');
      final c = await l.createMixtape(title: 'C');
      expect(l.mixtapes.map((m) => m.title), ['C', 'B', 'First']);
      await l.saveMixtape(a.copyWith(title: 'A', sideA: a.songs.reversed.toList(), sideB: const []));
      await l.deleteMixtape(b.id);
      expect(calls, 5);
      await l.close();
      l = await open();
      expect(l.mixtapes.map((m) => m.id), [c.id, a.id]);
      final back = l.mixtape(a.id)!;
      expect((back.title, back.createdAt, back.sideB.length), ('A', a.createdAt, 0));
      expect(back.sideA.map((t) => t.id), ['file:x', 'youtube:00000000001']);
      expect(l.mixtape(b.id), isNull);
    });

    test('a corrupt file falls back to its backup, also at the start after that', () async {
      var l = await open();
      final m = await l.createMixtape(title: 'M');
      await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000001'));
      await l.close();
      doc('mixtapes.json').writeAsStringSync('{"version":1,"items":[garb');
      for (var i = 0; i < 2; i++) {
        l = await open();
        expect(l.mixtapes.single.title, 'M');
        await l.close();
        expect(names().where((n) => n.startsWith('mixtapes.corrupt-')), hasLength(1));
      }
    });

    test('of earlier versions, with a length in minutes, still load', () async {
      dir.createSync();
      doc('mixtapes.json').writeAsStringSync(jsonEncode({
        'version': 1,
        'items': [
          for (final minutes in [60, 90, 'odd'])
            {
              'id': 'm$minutes', 'title': 'T', 'note': 'n\no', 'label': 4, 'minutes': minutes, 'created': 5, //
              'a': [track('youtube:00000000001').toJson()], 'b': [track('file:x').toJson()],
            },
        ],
      }));
      final l = await open();
      expect(l.mixtapes.map((m) => m.id), ['m60', 'm90', 'modd']);
      final m = l.mixtapes.first;
      expect((m.note, m.labelColor, m.createdAt.microsecondsSinceEpoch), ('n\no', 4, 5));
      expect(m.songs.map((t) => t.id), ['youtube:00000000001', 'file:x']);
      expect(names(), ['mixtapes.json'], reason: 'nothing to repair');
    });

    test('saving copies the lists it is given; newest first; delete', () async {
      final l = await open();
      final a = await l.createMixtape(title: 'A');
      final b = await l.createMixtape(title: '  ');
      final side = [track('youtube:00000000001')];
      await l.saveMixtape(a.copyWith(sideA: side));
      side.add(track('youtube:00000000001'));
      expect(l.mixtape(a.id)!.sideA, hasLength(1));
      expect(() => l.mixtapes.clear(), throwsUnsupportedError);
      expect(() => l.mixtape(a.id)!.sideA.clear(), throwsUnsupportedError);
      expect(l.mixtapes.map((m) => m.title), ['Untitled mixtape', 'A']);
      await l.deleteMixtape(b.id);
      expect(l.mixtapes.single.id, a.id);
    });

    test('share codes import as a new mixtape', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Für 🎧');
      await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000001', title: '夜'));
      final copy = await l.importShareCode(l.shareCode(l.mixtape(m.id)!));
      expect(copy.id, isNot(m.id));
      expect(l.mixtapes.first.id, copy.id);
      expect(copy.sideA.single.title, '夜');
      await expectLater(l.importShareCode('nope'), failure(FailureKind.badLink));
      expect(l.mixtapes, hasLength(2));
    });
  });

  group('playlists of earlier versions', () {
    Map<String, Object?> list(String id, {Object? title = 'List', Object? created = 0, List<Object?>? songs}) =>
        {'id': id, 'title': title, 'created': created, 'tracks': songs ?? [track('youtube:00000000001').toJson()]};
    void write(List<Object?> lists, [String name = 'playlists.json']) {
      dir.createSync(recursive: true);
      doc(name).writeAsStringSync(jsonEncode({'version': 1, 'items': lists}));
    }

    List<String> moved() => names().where((n) => n.startsWith('playlists.moved-')).toList();
    List<String> inPlace() => names().where((n) => n.startsWith('playlists.json')).toList();

    test('become mixtapes with every song in order, newest first', () async {
      var l = await open();
      final mine = await l.createMixtape(title: 'Mine', labelColor: 3, note: 'kept');
      await l.close();
      final late = DateTime(2100).microsecondsSinceEpoch;
      final songs = [
        for (var i = 0; i < 1500; i++) track(i.isEven ? 'youtube:$i' : 'file:$i', seconds: i % 3 * 100, link: 'C:/$i.mp3'),
      ];
      write([
        list('new', created: late, songs: [...songs.map((t) => t.toJson()), songs.first.toJson()]),
        list('b', created: 20, title: ' '),
        list('empty', created: 10, songs: []),
        list('long', created: 9, title: '${'x' * 119}🎧'),
        for (var i = 8; i > 0; i--) list('more$i', created: i),
      ]);
      final original = doc('playlists.json').readAsStringSync();
      for (var i = 0; i < 2; i++) {
        l = await open();
        expect(l.mixtapes.map((m) => m.id), ['new', mine.id, 'b', 'empty', 'long', for (var i = 8; i > 0; i--) 'more$i']);
        final big = l.mixtape('new')!;
        expect(big.songs.map((t) => jsonEncode(t)), songs.map((t) => jsonEncode(t)));
        expect((big.title, big.createdAt), ('List', DateTime(2100)));
        final (a, b) = (big.length(TapeSide.a).inSeconds, big.length(TapeSide.b).inSeconds);
        expect((a - b).abs(), lessThan(1000));
        expect([l.mixtape('b')!.title, l.mixtape('long')!.title], ['Untitled mixtape', 'x' * 119]);
        expect(l.mixtape('empty')!.isEmpty, isTrue);
        expect((l.mixtape(mine.id)!.note, l.mixtape(mine.id)!.labelColor), ('kept', 3));
        final labels = [for (final m in l.mixtapes) if (m.id != mine.id) m.labelColor];
        expect(labels.toSet(), {0, 1, 2, 3, 4, 5});
        for (var i = 1; i < labels.length; i++) {
          expect(labels[i], isNot(labels[i - 1]));
        }
        await l.close();
        expect(inPlace(), isEmpty);
        expect(doc(moved().single).readAsStringSync(), original);
      }
    });

    test('are on disk as mixtapes as soon as the library is open', () async {
      write([list('p')]);
      await open();
      expect(jsonDecode(doc('mixtapes.json').readAsStringSync())['items'][0]['id'], 'p');
      expect(inPlace(), isEmpty);
    });

    test('do not come back when the mixtape is deleted, whatever was lying around', () async {
      write([list('p')]);
      write([list('p'), list('deleted long ago')], 'playlists.json.bak');
      doc('playlists.json.tmp').writeAsStringSync('{"vers');
      var l = await open();
      expect(l.mixtapes.map((m) => m.id), ['p']);
      await l.deleteMixtape('p');
      await l.close();
      l = await open();
      expect(l.mixtapes, isEmpty);
      expect((inPlace().length, moved().length), (0, 3));
    });

    test('a crash before the old file was put away changes nothing', () async {
      write([list('p'), list('q')]);
      write([list('old')], 'playlists.json.bak');
      var l = await open();
      await l.saveMixtape(l.mixtape('p')!.copyWith(title: 'Renamed'));
      await l.close();
      write([list('p'), list('q')]);
      l = await open();
      expect(l.mixtapes.map((m) => (m.id, m.title)), [('p', 'Renamed'), ('q', 'List')]);
      expect(inPlace(), isEmpty);
    });

    test('one whose id is already there is left alone', () async {
      dir.createSync();
      var l = await open();
      await l.saveMixtape(Mixtape(id: 'p', title: 'Here', createdAt: DateTime(2026)));
      await l.close();
      write([list('p'), list('q')]);
      l = await open();
      expect(l.mixtapes.map((m) => m.title), ['Here', 'List']);
      expect(l.mixtape('p')!.isEmpty, isTrue);
    });

    test('when they cannot be saved the library still opens, and the next save finishes it', () async {
      write([list('p'), list('q')]);
      final block = Directory(p.join(dir.path, 'mixtapes.json.tmp'))..createSync();
      final l = await open();
      expect(l.mixtapes.map((m) => m.id), ['p', 'q']);
      expect(inPlace(), ['playlists.json']);
      await expectLater(l.deleteMixtape('p'), failure(FailureKind.storage));
      expect(inPlace(), ['playlists.json']);
      block.deleteSync();
      await l.close();
      expect(inPlace(), isEmpty);
      expect((await open()).mixtapes.map((m) => m.id), ['q']);
    });

    test('when they were never saved the next start does it again', () async {
      write([list('p')]);
      final block = Directory(p.join(dir.path, 'mixtapes.json.tmp'))..createSync();
      await expectLater((await open()).close(), failure(FailureKind.storage));
      expect(inPlace(), ['playlists.json']);
      block.deleteSync();
      expect((await open()).mixtapes.single.id, 'p');
      expect(inPlace(), isEmpty);
    });

    test('a file that cannot be renamed yet is put away later', () async {
      write([list('p')]);
      final held = await doc('playlists.json').open();
      final l = await open();
      expect(l.mixtapes.single.id, 'p');
      expect(inPlace(), ['playlists.json']);
      await held.close();
      await l.deleteMixtape('p');
      expect(inPlace(), isEmpty);
    }, testOn: 'windows');

    test('a damaged file is set aside and its backup used', () async {
      write([list('p')], 'playlists.json.bak');
      doc('playlists.json').writeAsStringSync('{"version":1,"items":[garb');
      for (var i = 0; i < 2; i++) {
        final l = await open();
        expect(l.mixtapes.single.id, 'p');
        await l.close();
        expect(names().where((n) => n.startsWith('playlists.corrupt-')), hasLength(1));
        expect((inPlace().length, moved().length), (0, 1));
      }
    });

    test('with only the temporary file left, that one counts', () async {
      write([list('p')], 'playlists.json.tmp');
      write([list('older')], 'playlists.json.bak');
      expect((await open()).mixtapes.single.id, 'p');
      expect(inPlace(), isEmpty);
    });

    test('one bad entry costs only itself, a bad song only the song, and the original is kept', () async {
      write([
        list('p', songs: [track('youtube:00000000001').toJson(), {'id': 5}, track('audius:2').toJson(), track('file:3').toJson()]),
        list('x' * 65), list(''), list('title', title: 5), list('date', created: 'x'), {'id': 'none'}, 7, null, //
        list('q'),
      ]);
      final original = doc('playlists.json').readAsStringSync();
      final l = await open();
      expect(l.mixtapes.map((m) => m.id), ['p', 'q']);
      expect(l.mixtape('p')!.songs.map((t) => t.id), ['youtube:00000000001', 'file:3']);
      expect(doc(moved().single).readAsStringSync(), original);
    });
  });

  group('songs from services earlier versions had', () {
    test('are left out, the rest stays, and the old files are kept', () async {
      var l = await open();
      await l.toggleLike(track('youtube:00000000001'));
      await l.toggleLike(track('youtube:00000000002'));
      final m = await l.createMixtape(title: 'M');
      await l.saveMixtape(m.copyWith(sideA: [track('youtube:00000000001'), track('youtube:00000000002')]));
      await l.close();
      for (final name in ['liked', 'mixtapes']) {
        doc('$name.json').writeAsStringSync(doc('$name.json').readAsStringSync().replaceAll('youtube:00000000002', 'audius:2'));
      }
      for (var i = 0; i < 2; i++) {
        l = await open();
        for (final list in [l.liked, l.mixtapes.single.songs]) {
          expect(list.map((t) => t.id), ['youtube:00000000001']);
        }
        await l.close();
        final kept = names().where((n) => n.contains('.corrupt-'));
        expect(kept, hasLength(2), reason: 'once each');
        for (final n in kept) {
          expect(doc(n).readAsStringSync(), contains('audius:2'));
        }
      }
    });

    test('are counted when they come with a backup', () async {
      final l = await open();
      await l.toggleLike(track('youtube:00000000001'));
      await l.createMixtape(title: 'M', songs: [track('youtube:00000000001')]);
      final j = jsonDecode(l.exportBackup()) as Map<String, dynamic>;
      (j['liked'] as List).add(track('archive:2').toJson());
      j['mixtapes'][0]['id'] = 'other';
      (j['mixtapes'][0]['b'] as List).add(track('spotify:3').toJson());
      j['playlists'] = [
        {'id': 'list', 'title': 'L', 'created': 0, 'tracks': [track('spotify:3').toJson(), track('youtube:00000000001').toJson()]},
      ];
      expect(await l.importBackup(jsonEncode(j)), 3);
      expect(l.exportBackup(), isNot(anyOf(contains('archive:'), contains('spotify:'))));
      expect(l.mixtapes, hasLength(3));
      expect(l.mixtape('list')!.songs, hasLength(1));
      expect(await l.importBackup(l.exportBackup()), 0);
    });
  });

  test('a backup neither holds nor brings the account', () async {
    final l = await open();
    await l.setSetting('account.windows', true);
    await l.setSetting('skin', 2);
    final j = jsonDecode(l.exportBackup()) as Map<String, dynamic>;
    expect(j['settings'], {'skin': 2});
    j['settings']['account.macOS'] = true;
    await l.importBackup(jsonEncode(j));
    expect(l.setting('account.macOS', false), isFalse);
    expect(l.setting('account.windows', false), isTrue);
  });

  test('a backup sets looks, sounds and searches, and nothing else', () async {
    final l = await open(), j = jsonDecode(l.exportBackup()) as Map<String, dynamic>;
    await l.setSetting('updateLook', true);
    expect((jsonDecode(l.exportBackup()) as Map)['settings'], isEmpty);
    j['settings'] = {'skin': 1, 'level_key': 4, 'searches': '["a"]', 'updateLook': false, 'trayKnown': true, 'anything': 1};
    final fresh = await LocalLibrary.open(dir: Directory(p.join(root.path, 'fresh')));
    await fresh.importBackup(jsonEncode(j));
    expect((jsonDecode(fresh.exportBackup()) as Map)['settings'], {'skin': 1, 'level_key': 4, 'searches': '["a"]'});
    expect(fresh.setting('updateLook', true), isTrue);
  });

  test('a backup with endless lists or mixtapes is refused before it fills the memory', () async {
    final l = await open(), j = jsonDecode(l.exportBackup()) as Map<String, dynamic>;
    await expectLater(l.importBackup('[' * 20000000), failure(FailureKind.badLink));
    j['mixtapes'] = List.filled(5001, {'id': 'x', 'title': 'T', 'created': 0, 'a': [], 'b': []});
    await expectLater(l.importBackup(jsonEncode(j)), failure(FailureKind.badLink));
    expect(l.mixtapes, isEmpty);
  });

  test('a backup of an earlier version comes in, however long its queue was', () async {
    final l = await open();
    final j = jsonDecode(l.exportBackup()) as Map<String, dynamic>;
    j['settings'] = {'skin': 3, 'playerQueue': 'x' * 300000, 'windowPlace': '1,2,3,4'};
    await l.importBackup(jsonEncode(j));
    expect(l.setting('skin', 0), 3);
    expect(l.setting('playerQueue', ''), '');
    j['settings'] = {'skin': 'x' * 300000};
    await expectLater(l.importBackup(jsonEncode(j)), failure(FailureKind.badLink));
  });

  test('a backup does not say where files are, nor what this device was doing', () async {
    final l = await open();
    const path = r'C:\Users\Some One\Music\a.mp3';
    final own = track('file:1', link: path);
    await l.toggleLike(own);
    await l.addRecent(own);
    await l.createMixtape(title: 'Mix', songs: [own]);
    for (final key in ['playerQueue', 'playerSpot', 'windowSpot', 'trayKnown']) {
      await l.setSetting(key, path);
    }
    final json = l.exportBackup();
    expect(json, allOf(contains('file:1'), isNot(contains('Users'))));
    expect((jsonDecode(json) as Map)['settings'], isEmpty);
    expect(l.liked.single.link, path);
  });

  group('own files', () {
    File song(String name, [String text = 'not really music']) =>
        File(p.join(root.path, 'music', name))
          ..createSync(recursive: true)
          ..writeAsStringSync(text);

    test('adds supported files once', () async {
      final l = await open();
      final f = song('Ärzte - Lied.MP3');
      final paths = [f.path, f.path, song('b.flac').path, song('film.mp4').path, song('x.txt').path, '${f.path}x.mp3'];
      expect(await l.addFiles(paths), 2);
      expect(await l.addFiles(paths), 0);
      final both = await Future.wait([l.addFiles([song('c.ogg').path]), l.addFiles([song('c.ogg').path])]);
      expect(both, unorderedEquals([1, 0]));
      final t = l.files.first;
      expect(t.id, matches(RegExp(r'^file:[0-9a-f]{40}$')));
      expect([t.artist, t.title, t.duration, t.link], ['Ärzte', 'Lied', Duration.zero, f.path]);
      expect(l.localPath(t.id), f.path);
    });

    test('never changes or deletes them', () async {
      final l = await open();
      final f = song('a.mp3', 'precious');
      final before = f.lastModifiedSync();
      await l.addFiles([f.path]);
      final id = l.files.single.id;
      await l.toggleLike(l.files.single);
      await l.updateFileDuration(id, const Duration(seconds: 5));
      await l.removeFile(id);
      await l.close();
      final again = await open();
      expect(again.files, isEmpty);
      expect(again.localPath(id), isNull);
      expect(f.readAsStringSync(), 'precious');
      expect(f.lastModifiedSync(), before);
    });

    test('a file that went away has no local path', () async {
      final l = await open();
      final f = song('a.mp3');
      await l.addFiles([f.path]);
      f.deleteSync();
      expect(l.localPath(l.files.single.id), isNull);
    });

    test('a YouTube song gets a length only where it had none', () async {
      final l = await open();
      Track t(int seconds) => Track(id: 'youtube:abcdefghijk', title: 'A', artist: 'B', duration: Duration(seconds: seconds));
      await l.toggleLike(t(0));
      final m = await l.createMixtape(title: 'Mix', songs: [t(200)]);
      await l.updateFileDuration(t(0).id, const Duration(seconds: 201));
      expect(l.liked.single.duration.inSeconds, 201);
      expect(l.mixtape(m.id)!.total.inSeconds, 200);
    });

    test('the player can fill in the length', () async {
      final l = await open();
      await l.addFiles([song('a.mp3').path]);
      final id = l.files.single.id;
      await l.toggleLike(l.files.single);
      await l.addRecent(l.files.single);
      final m = await l.createMixtape(title: 'Mix', songs: l.files);
      expect(await l.addToMixtape(m.id, TapeSide.b, l.files.single), isTrue);
      expect(l.mixtape(m.id)!.total, Duration.zero);
      for (final length in const [Duration(minutes: 4), Duration(hours: 3)]) {
        await l.updateFileDuration(id, length);
        await l.updateFileDuration(id, Duration.zero);
        for (final t in [l.files.single, l.liked.single, l.recent.single, ...l.mixtape(m.id)!.songs]) {
          expect(t.duration, length);
        }
      }
      expect(l.mixtape(m.id)!.songs, hasLength(2));
      await l.close();
      expect((await open()).mixtape(m.id)!.total, const Duration(hours: 6));
    });
  });

  group('backup', () {
    /// As earlier versions wrote it.
    Map<String, dynamic> old(String json) {
      final j = jsonDecode(json) as Map<String, dynamic>;
      j['mixtapes'][0]['minutes'] = 60;
      return j
        ..['playlists'] = [
          {
            'id': 'list', 'title': ' ${'x' * 130}', 'created': 7, //
            'tracks': [track('youtube:00000000001').toJson(), track('file:2', seconds: 0).toJson(), track('youtube:00000000003').toJson()],
          },
          {'id': 'second', 'title': '', 'created': 6, 'tracks': []},
        ];
    }

    Future<String> sample() async {
      final l = await open();
      await l.toggleLike(track('youtube:00000000001', title: 'Песня 🎵'));
      await l.addRecent(track('youtube:00000000002'));
      final m = await l.createMixtape(title: 'Mix');
      await l.addToMixtape(m.id, TapeSide.b, track('youtube:00000000001', seconds: 9000));
      await l.setSetting('skin', 2);
      final json = l.exportBackup();
      await l.close();
      dir.deleteSync(recursive: true);
      return json;
    }

    test('restores into an empty library, and twice is the same as once', () async {
      final json = await sample();
      final l = await open();
      await l.importBackup(json);
      expect(l.exportBackup(), json);
      await l.importBackup(json);
      expect(l.exportBackup(), json);
    });

    test('merges without touching what is here', () async {
      final json = await sample();
      final l = await open();
      await l.toggleLike(track('youtube:00000000007'));
      await l.setSetting('skin', 1);
      await l.importBackup(json);
      expect(l.liked.map((t) => t.id), ['youtube:00000000007', 'youtube:00000000001']);
      expect(l.setting('skin', 0), 1);
      final m = l.mixtapes.single;
      await l.saveMixtape(m.copyWith(title: 'Renamed'));
      await l.importBackup(json);
      expect(l.mixtapes.single.title, 'Renamed');
    });

    test('playlists of an old backup come in as mixtapes, and only once', () async {
      final json = await sample();
      expect(json, isNot(anyOf(contains('playlists'), contains('minutes'))));
      final l = await open();
      final mine = await l.createMixtape(title: 'Mine');
      final backup = jsonEncode(old(json));
      expect(await l.importBackup(backup), 0);
      expect(l.mixtapes.map((m) => m.title), ['Mine', 'Mix', 'x' * 120, 'Untitled mixtape']);
      final list = l.mixtape('list')!;
      expect(list.songs.map((t) => t.id), ['youtube:00000000001', 'file:2', 'youtube:00000000003']);
      expect((list.sideA.length, list.createdAt.microsecondsSinceEpoch), (1, 7));
      expect(l.mixtape('second')!.labelColor, isNot(list.labelColor));
      final after = l.exportBackup();
      await l.importBackup(backup);
      expect(l.exportBackup(), after);

      await l.saveMixtape(list.copyWith(title: 'Renamed', sideA: const [], sideB: const []));
      await l.importBackup(backup);
      expect((l.mixtape('list')!.title, l.mixtape('list')!.isEmpty), ('Renamed', true));
      await l.importBackup(json);
      expect(l.mixtapes, hasLength(4));
      expect(l.mixtapes.first.id, mine.id);
    });

    test('a backup of the same library brings no playlist twice after the move', () async {
      final json = await sample();
      final j = old(json);
      dir.createSync();
      doc('playlists.json').writeAsStringSync(jsonEncode({'version': 1, 'items': j['playlists']}));
      final l = await open();
      await l.importBackup(jsonEncode(j));
      expect(l.mixtapes.map((m) => m.id).skip(1), ['list', 'second']);
    });

    test('one invalid part means nothing is imported', () async {
      final json = await sample();
      final l = await open();
      final before = names();
      final edits = <void Function(Map<String, dynamic>)>[
        (j) => j['app'] = 'other',
        (j) => j['version'] = 3,
        (j) => j.remove('recent'),
        (j) => (j['liked'] as List).add({'id': 'youtube:00000000003'}),
        (j) => j['mixtapes'][0]['b'][0]['ms'] = -1,
        (j) => (j['mixtapes'][0]['b'] as List).add(j['mixtapes'][0]['b'][0]),
        (j) => j['mixtapes'][0]['title'] = 'x' * 121,
        (j) => j['settings']['x'] = [1],
        (j) => j['playlists'] = 'none',
        (j) => j['playlists'][0]['id'] = '',
        (j) => (j['playlists'][0]['tracks'] as List).add({'id': 'youtube:00000000003'}),
      ];
      for (final edit in edits) {
        final j = old(json);
        edit(j);
        await expectLater(l.importBackup(jsonEncode(j)), failure(FailureKind.badLink));
      }
      for (final text in ['', '[]', 'null', '{"app":']) {
        await expectLater(l.importBackup(text), failure(FailureKind.badLink));
      }
      expect([l.liked, l.recent, l.mixtapes], everyElement(isEmpty));
      expect(names(), before);
    });

    test('nothing in it is ever asked for, and no queue comes with it', () async {
      final l = await open();
      Map<String, Object?> song(String id) => {
            'id': id, 'title': 'T\u202e', 'artist': 'A', 'ms': 1000, 'art': 'http://10.0.0.1/', 'link': 'https://evil.test/'};
      await l.importBackup(jsonEncode({
        'app': 'soundlounge', 'version': 1, 'recent': [], 'mixtapes': [], //
        'liked': [song('youtube:abcdefghijk'), song('file:1')],
        'settings': {'playerQueue': '{"tracks":[]}', 'windowSpot': '0,0,9,9', 'skin': 1},
      }));
      expect(l.exportBackup(), isNot(anyOf(contains('evil'), contains('10.0.0.1'), contains('\u202e'))));
      expect([l.liked.first.link, l.liked.last.link, l.liked.last.artUrl],
          ['https://www.youtube.com/watch?v=abcdefghijk', null, null]);
      expect([l.setting('playerQueue', ''), l.setting('windowSpot', ''), l.setting('skin', 0)], ['', '', 1]);
    });

    test('absurd sizes are refused', () async {
      final l = await open();
      Future<void> refused(Map<String, Object?> part) => expectLater(
          l.importBackup(jsonEncode({
            'app': 'soundlounge', 'version': 1, 'liked': [], 'recent': [], 'mixtapes': [], 'settings': {}, ...part})),
          failure(FailureKind.badLink));
      final song = track('youtube:abcdefghijk').toJson();
      await refused({'liked': List.filled(100001, song)});
      await refused({'settings': {for (var i = 0; i < 101; i++) 'x$i': i}});
      await refused({'settings': {'searches': 'x' * 100001}});
      await refused({'playlists': [{'id': 'x' * 65, 'title': 'T', 'created': 0, 'tracks': []}]});
      expect(l.liked, isEmpty);
    });

    test('a path from a backup is never opened', () async {
      final f = File(p.join(root.path, 'private.mp3'))..writeAsStringSync('x');
      final l = await open();
      await l.importBackup(jsonEncode({
        'app': 'soundlounge', 'version': 1, 'recent': [], 'mixtapes': [], 'settings': {}, //
        'liked': [track('file:1', link: f.path).toJson()],
      }));
      expect(l.liked, hasLength(1));
      expect(l.localPath('file:1'), isNull);
    });
  });

  test('a playlist that is still being looked for is kept on this device, and not in backups', () async {
    final l = await open();
    expect(l.bringing, isNull);
    await l.keepBringing({'title': 'Road trip'});
    await l.close();
    final again = await open();
    expect(again.bringing, {'title': 'Road trip'});
    expect(again.exportBackup(), isNot(contains('Road trip')));
    await again.keepBringing(null);
    await again.close();
    expect((await open()).bringing, isNull);
  });
}
