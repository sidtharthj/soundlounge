import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/data/json_store.dart';
import 'package:soundlounge/data/local_library.dart';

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
      final m = await l.createMixtape(title: 'Mix', minutes: 90, labelColor: 2, note: 'hi\nyou');
      expect(calls, 7);
      await l.close();

      l = await open();
      expect(l.liked.map((t) => t.id), ['youtube:00000000003', 'youtube:00000000001']);
      expect(l.isLiked('youtube:00000000001'), isTrue);
      expect(l.isLiked('youtube:00000000002'), isFalse);
      expect(l.recent.single.title, 'Song youtube:00000000009');
      expect(l.setting('volume', 1.0), 0.5);
      final back = l.mixtape(m.id)!;
      expect([back.title, back.minutes, back.labelColor, back.note, back.createdAt],
          ['Mix', 90, 2, 'hi\nyou', m.createdAt]);
    });

    test('recent is unique, newest first and at most 200', () async {
      final l = await open();
      await Future.wait([for (var i = 0; i < 205; i++) l.addRecent(track('youtube:$i'))]);
      await l.addRecent(track('youtube:100'));
      expect(l.recent, hasLength(200));
      expect(l.recent.take(2).map((t) => t.id), ['youtube:100', 'youtube:204']);
    });

    test('settings check types', () async {
      final l = await open();
      await l.setSetting('volume', 1);
      await l.setSetting('click', false);
      expect(l.setting('volume', 0.3), 1.0);
      expect(l.setting('click', true), isFalse);
      expect(l.setting('click', 7), 7);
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
        await l.flush();
        expect(doc('liked.json').existsSync(), isTrue);
      });

      test('with only the backup left', () async {
        doc('liked.json').deleteSync();
        expect((await open()).liked, hasLength(1));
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
    test('a side takes songs until it is exactly full', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      expect(await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000001', seconds: 1000)), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000002', seconds: 801)), isFalse);
      expect(l.whyNotOnTape(m.id, TapeSide.a, track('youtube:00000000002', seconds: 801)), contains('does not fit'));
      expect(await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000002', seconds: 800)), isTrue);
      expect(l.mixtape(m.id)!.left(TapeSide.a), Duration.zero);
      expect(await l.addToMixtape(m.id, TapeSide.a, track('youtube:00000000003', seconds: 1)), isFalse);
      expect(await l.addToMixtape(m.id, TapeSide.b, track('youtube:00000000003', seconds: 1800)), isTrue);
      expect(l.mixtape(m.id)!.sideA, hasLength(2));
    });

    test('once per side, both sides allowed, unknown length refused', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final t = track('youtube:00000000001');
      expect(await l.addToMixtape(m.id, TapeSide.a, t), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.a, t), isFalse);
      expect(l.whyNotOnTape(m.id, TapeSide.a, t), contains('already'));
      expect(await l.addToMixtape(m.id, TapeSide.b, t), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.b, track('youtube:00000000002', seconds: 0)), isFalse);
      expect(await l.addToMixtape('gone', TapeSide.b, track('youtube:00000000002')), isFalse);
    });

    test('adding several songs at once cannot overfill a side', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final done = await Future.wait(
          [for (var i = 0; i < 5; i++) l.addToMixtape(m.id, TapeSide.a, track('youtube:$i', seconds: 900))]);
      expect(done.where((x) => x), hasLength(2));
    });

    test('saving refuses broken tapes and changes nothing', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final bad = [
        m.copyWith(sideA: [track('youtube:00000000001', seconds: 1801)]),
        m.copyWith(sideB: [track('youtube:00000000001', seconds: 1800), track('youtube:00000000002', seconds: 1)]),
        m.copyWith(sideB: [track('youtube:00000000001'), track('youtube:00000000001')]),
        m.copyWith(title: 'x' * 121),
        Mixtape(id: 'y', title: 'Odd', createdAt: DateTime(2026), minutes: 600),
      ];
      for (final b in bad) {
        await expectLater(l.saveMixtape(b), failure(FailureKind.storage));
      }
      expect(l.mixtapes.single, same(l.mixtape(m.id)));
      expect(l.mixtapes.single.sideA, isEmpty);
      await expectLater(l.createMixtape(title: 'x', minutes: 45), failure(FailureKind.storage));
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
      expect(l.mixtapes.map((m) => m.title), ['Untitled tape', 'A']);
      await l.deleteMixtape(b.id);
      expect(l.mixtapes.single.id, a.id);
    });

    test('share codes import as a new tape', () async {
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

  group('playlists', () {
    test('newest first, renamed, reordered, deleted, and there after reopening', () async {
      var l = await open();
      var calls = 0;
      l.addListener(() => calls++);
      final a = await l.createPlaylist(' Für 🎧 ', tracks: [track('youtube:00000000001'), track('file:x'), track('youtube:00000000001')]);
      final b = await l.createPlaylist('  ');
      final c = await l.createPlaylist('C');
      expect(l.playlists.map((p) => p.title), ['C', 'Untitled playlist', 'Für 🎧']);
      expect(a.tracks.map((t) => t.id), ['youtube:00000000001', 'file:x'], reason: 'each song once');
      await l.savePlaylist(a.copyWith(title: 'A', tracks: a.tracks.reversed.toList()));
      await l.deletePlaylist(b.id);
      await l.deletePlaylist('gone');
      expect(calls, 5);
      await l.close();
      l = await open();
      expect(l.playlists.map((p) => p.id), [c.id, a.id]);
      final back = l.playlist(a.id)!;
      expect((back.title, back.createdAt, back.tracks.map((t) => t.id).join(' ')), ('A', a.createdAt, 'file:x youtube:00000000001'));
      expect(l.playlist(b.id), isNull);
    });

    test('takes any number of songs, each once', () async {
      final l = await open();
      final p = await l.createPlaylist('Long');
      final added = await Future.wait([
        for (var i = 0; i < 1000; i++) l.addToPlaylist(p.id, track('youtube:${i % 500}', seconds: 9000)),
      ]);
      expect(added.where((x) => x), hasLength(500));
      expect(l.playlist(p.id)!.tracks, hasLength(500));
      expect(l.playlist(p.id)!.tracks.last.id, 'youtube:499');
    });

    test('lists handed in or out cannot change it from outside', () async {
      final l = await open();
      final mine = [track('youtube:00000000001')];
      final p = await l.createPlaylist('P', tracks: mine);
      mine.add(track('youtube:00000000002'));
      expect(l.playlist(p.id)!.tracks, hasLength(1));
      expect(() => l.playlist(p.id)!.tracks.clear(), throwsUnsupportedError);
      expect(() => l.playlists.clear(), throwsUnsupportedError);
    });

    test('one that is gone is not brought back by a late change', () async {
      final l = await open();
      final p = await l.createPlaylist('P');
      await l.deletePlaylist(p.id);
      await expectLater(l.savePlaylist(p), failure(FailureKind.storage));
      await expectLater(l.addToPlaylist(p.id, track('youtube:00000000001')), failure(FailureKind.storage));
      expect(l.playlists, isEmpty);
    });

    test('a corrupt file falls back to its backup', () async {
      var l = await open();
      final p = await l.createPlaylist('P');
      await l.addToPlaylist(p.id, track('youtube:00000000001'));
      await l.close();
      doc('playlists.json').writeAsStringSync('{"version":1,"items":[garb');
      l = await open();
      expect(l.playlists.single.title, 'P');
      expect(names().where((n) => n.startsWith('playlists.corrupt-')), hasLength(1));
    });
  });

  group('songs from services earlier versions had', () {
    test('are left out, the rest stays, and the old files are kept', () async {
      var l = await open();
      await l.toggleLike(track('youtube:00000000001'));
      await l.toggleLike(track('youtube:00000000002'));
      await l.createPlaylist('P', tracks: [track('youtube:00000000001'), track('youtube:00000000002')]);
      final m = await l.createMixtape(title: 'M');
      await l.saveMixtape(m.copyWith(sideA: [track('youtube:00000000001'), track('youtube:00000000002')]));
      await l.close();
      for (final name in ['liked', 'playlists', 'mixtapes']) {
        doc('$name.json').writeAsStringSync(doc('$name.json').readAsStringSync().replaceAll('youtube:00000000002', 'audius:2'));
      }
      for (var i = 0; i < 2; i++) {
        l = await open();
        for (final list in [l.liked, l.playlists.single.tracks, l.mixtapes.single.sideA]) {
          expect(list.map((t) => t.id), ['youtube:00000000001']);
        }
        await l.close();
        final kept = names().where((n) => n.contains('.corrupt-'));
        expect(kept, hasLength(3), reason: 'once each');
        for (final n in kept) {
          expect(doc(n).readAsStringSync(), contains('audius:2'));
        }
      }
    });

    test('are counted when they come with a backup', () async {
      final l = await open();
      await l.toggleLike(track('youtube:00000000001'));
      await l.createPlaylist('P', tracks: [track('youtube:00000000001')]);
      final j = jsonDecode(l.exportBackup()) as Map<String, dynamic>;
      (j['liked'] as List).add(track('archive:2').toJson());
      j['playlists'][0]['id'] = 'other';
      (j['playlists'][0]['tracks'] as List).add(track('spotify:3').toJson());
      expect(await l.importBackup(jsonEncode(j)), 2);
      expect(l.exportBackup(), isNot(anyOf(contains('archive:'), contains('spotify:'))));
      expect(l.playlists, hasLength(2));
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
    await l.createPlaylist('P', tracks: [own]);
    final m = await l.createMixtape(title: 'Mix');
    await l.addToMixtape(m.id, TapeSide.a, own);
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

    test('the player can fill in the length', () async {
      final l = await open();
      await l.addFiles([song('a.mp3').path]);
      final id = l.files.single.id;
      await l.toggleLike(l.files.single);
      await l.addRecent(l.files.single);
      await l.createPlaylist('P', tracks: l.files);
      final m = await l.createMixtape(title: 'Mix');
      expect(await l.addToMixtape(m.id, TapeSide.a, l.files.single), isFalse);
      await l.updateFileDuration(id, const Duration(minutes: 3));
      expect(await l.addToMixtape(m.id, TapeSide.a, l.files.single), isTrue);
      await l.updateFileDuration(id, const Duration(minutes: 4));
      for (final t in [l.files.single, l.liked.single, l.recent.single, l.playlists.single.tracks.single, l.mixtape(m.id)!.sideA.single]) {
        expect(t.duration, const Duration(minutes: 4));
      }
      await l.updateFileDuration(id, const Duration(minutes: 31));
      expect(l.files.single.duration, const Duration(minutes: 31));
      expect(l.mixtape(m.id)!.sideA.single.duration, const Duration(minutes: 4));
      await l.updateFileDuration(id, Duration.zero);
      expect(l.files.single.duration, const Duration(minutes: 31));
    });
  });

  group('backup', () {
    Future<String> sample() async {
      final l = await open();
      await l.toggleLike(track('youtube:00000000001', title: 'Песня 🎵'));
      await l.addRecent(track('youtube:00000000002'));
      final m = await l.createMixtape(title: 'Mix');
      await l.addToMixtape(m.id, TapeSide.b, track('youtube:00000000001'));
      await l.createPlaylist('List', tracks: [track('youtube:00000000001'), track('youtube:00000000002')]);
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

    test('playlists merge, and a backup from before there were any still loads', () async {
      final json = await sample();
      final l = await open();
      final mine = await l.createPlaylist('Mine');
      await l.importBackup(json);
      expect(l.playlists.map((p) => p.title), ['Mine', 'List']);
      await l.savePlaylist(l.playlists.last.copyWith(title: 'Renamed', tracks: const []));
      await l.importBackup(json);
      expect(l.playlists.map((p) => (p.title, p.tracks.length)), [('Mine', 0), ('Renamed', 0)]);
      final old = jsonDecode(json) as Map<String, dynamic>..remove('playlists');
      await l.importBackup(jsonEncode(old));
      expect(l.playlists.first.id, mine.id);
      expect(l.playlists, hasLength(2));
    });

    test('one invalid part means nothing is imported', () async {
      final json = await sample();
      final l = await open();
      final before = names();
      final edits = <void Function(Map<String, dynamic>)>[
        (j) => j['app'] = 'other',
        (j) => j['version'] = 2,
        (j) => j.remove('recent'),
        (j) => (j['liked'] as List).add({'id': 'youtube:00000000003'}),
        (j) => j['mixtapes'][0]['b'][0]['ms'] = 1800001,
        (j) => j['settings']['x'] = [1],
        (j) => j['playlists'] = 'none',
        (j) => j['playlists'][0]['id'] = '',
        (j) => (j['playlists'][0]['tracks'] as List).add({'id': 'youtube:00000000003'}),
      ];
      for (final edit in edits) {
        final j = jsonDecode(json) as Map<String, dynamic>;
        edit(j);
        await expectLater(l.importBackup(jsonEncode(j)), failure(FailureKind.badLink));
      }
      for (final text in ['', '[]', 'null', '{"app":']) {
        await expectLater(l.importBackup(text), failure(FailureKind.badLink));
      }
      expect([l.liked, l.recent, l.playlists, l.mixtapes], everyElement(isEmpty));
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
}
