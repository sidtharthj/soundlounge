import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/data/json_store.dart';
import 'package:soundlounge/data/local_library.dart';

import 'fakes.dart';

Matcher failure(FailureKind kind) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', kind)
    .having((f) => f.message, 'message', allOf(isNotEmpty, endsWith('.'))));

void main() {
  late Directory root, dir;
  late FakeSource audius, youtube;
  final opened = <LocalLibrary>[];

  Future<LocalLibrary> open({Duration stall = const Duration(seconds: 30)}) async {
    final l = await LocalLibrary.open(dir: dir, sources: FakeRegistry([audius, youtube]), stallTimeout: stall);
    opened.add(l);
    return l;
  }

  File doc(String name) => File(p.join(dir.path, name));
  List<String> names([String sub = '']) =>
      Directory(p.join(dir.path, sub)).listSync().whereType<File>().map((f) => p.basename(f.path)).toList()..sort();

  Future<void> until(bool Function() test) async {
    final clock = Stopwatch()..start();
    while (!test()) {
      if (clock.elapsed > const Duration(seconds: 10)) fail('timed out');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('library');
    dir = Directory(p.join(root.path, 'data'));
    audius = FakeSource('audius');
    youtube = FakeSource('youtube', canDownload: false);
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
      await l.toggleLike(track('audius:1'));
      await l.toggleLike(track('audius:2'));
      await l.toggleLike(track('audius:3'));
      await l.toggleLike(track('audius:2'));
      await l.addRecent(track('audius:9'));
      await l.setSetting('volume', 0.5);
      final m = await l.createMixtape(title: 'Mix', minutes: 90, labelColor: 2, note: 'hi\nyou');
      expect(calls, 7);
      await l.close();

      l = await open();
      expect(l.liked.map((t) => t.id), ['audius:3', 'audius:1']);
      expect(l.isLiked('audius:1'), isTrue);
      expect(l.isLiked('audius:2'), isFalse);
      expect(l.recent.single.title, 'Song audius:9');
      expect(l.setting('volume', 1.0), 0.5);
      final back = l.mixtape(m.id)!;
      expect([back.title, back.minutes, back.labelColor, back.note, back.createdAt],
          ['Mix', 90, 2, 'hi\nyou', m.createdAt]);
    });

    test('recent is unique, newest first and at most 200', () async {
      final l = await open();
      await Future.wait([for (var i = 0; i < 205; i++) l.addRecent(track('audius:$i'))]);
      await l.addRecent(track('audius:100'));
      expect(l.recent, hasLength(200));
      expect(l.recent.take(2).map((t) => t.id), ['audius:100', 'audius:204']);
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
      await l.toggleLike(track('audius:1'));
      // A directory in the way of the temporary file makes writing impossible.
      final block = Directory(p.join(dir.path, 'liked.json.tmp'))..createSync();
      await expectLater(l.toggleLike(track('audius:2')), failure(FailureKind.storage));
      expect(l.liked, hasLength(2));
      block.deleteSync();
      await l.flush();
      expect(jsonDecode(doc('liked.json').readAsStringSync())['items'], hasLength(2));
    });

    group('after a crash', () {
      setUp(() async {
        final l = await open();
        await l.toggleLike(track('audius:1'));
        await l.toggleLike(track('audius:2'));
        await l.setSetting('skin', 3);
        await l.close();
      });

      test('while writing the temporary file', () async {
        doc('liked.json.tmp').writeAsStringSync('{"version":1,"ite');
        final l = await open();
        expect(l.liked, hasLength(2));
        await l.toggleLike(track('audius:3'));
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
        expect(l.liked.single.id, 'audius:1');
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
        await l.toggleLike(track('audius:5'));
        await l.close();
        l = await open();
        expect(l.liked.single.id, 'audius:5');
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
      expect(await l.addToMixtape(m.id, TapeSide.a, track('audius:1', seconds: 1000)), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.a, track('audius:2', seconds: 801)), isFalse);
      expect(l.whyNotOnTape(m.id, TapeSide.a, track('audius:2', seconds: 801)), contains('does not fit'));
      expect(await l.addToMixtape(m.id, TapeSide.a, track('audius:2', seconds: 800)), isTrue);
      expect(l.mixtape(m.id)!.left(TapeSide.a), Duration.zero);
      expect(await l.addToMixtape(m.id, TapeSide.a, track('audius:3', seconds: 1)), isFalse);
      expect(await l.addToMixtape(m.id, TapeSide.b, track('audius:3', seconds: 1800)), isTrue);
      expect(l.mixtape(m.id)!.sideA, hasLength(2));
    });

    test('once per side, both sides allowed, unknown length refused', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final t = track('audius:1');
      expect(await l.addToMixtape(m.id, TapeSide.a, t), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.a, t), isFalse);
      expect(l.whyNotOnTape(m.id, TapeSide.a, t), contains('already'));
      expect(await l.addToMixtape(m.id, TapeSide.b, t), isTrue);
      expect(await l.addToMixtape(m.id, TapeSide.b, track('audius:2', seconds: 0)), isFalse);
      expect(await l.addToMixtape('gone', TapeSide.b, track('audius:2')), isFalse);
    });

    test('adding several songs at once cannot overfill a side', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final done = await Future.wait(
          [for (var i = 0; i < 5; i++) l.addToMixtape(m.id, TapeSide.a, track('audius:$i', seconds: 900))]);
      expect(done.where((x) => x), hasLength(2));
    });

    test('saving refuses broken tapes and changes nothing', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Mix');
      final bad = [
        m.copyWith(sideA: [track('audius:1', seconds: 1801)]),
        m.copyWith(sideB: [track('audius:1', seconds: 1800), track('audius:2', seconds: 1)]),
        m.copyWith(sideB: [track('audius:1'), track('audius:1')]),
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
      final side = [track('audius:1')];
      await l.saveMixtape(a.copyWith(sideA: side));
      side.add(track('audius:1'));
      expect(l.mixtape(a.id)!.sideA, hasLength(1));
      expect(() => l.mixtapes.clear(), throwsUnsupportedError);
      expect(l.mixtapes.map((m) => m.title), ['Untitled tape', 'A']);
      await l.deleteMixtape(b.id);
      expect(l.mixtapes.single.id, a.id);
    });

    test('share codes import as a new tape', () async {
      final l = await open();
      final m = await l.createMixtape(title: 'Für 🎧');
      await l.addToMixtape(m.id, TapeSide.a, track('audius:1', title: '夜'));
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
      final a = await l.createPlaylist(' Für 🎧 ', tracks: [track('audius:1'), track('file:x'), track('audius:1')]);
      final b = await l.createPlaylist('  ');
      final c = await l.createPlaylist('C');
      expect(l.playlists.map((p) => p.title), ['C', 'Untitled playlist', 'Für 🎧']);
      expect(a.tracks.map((t) => t.id), ['audius:1', 'file:x'], reason: 'each song once');
      await l.savePlaylist(a.copyWith(title: 'A', tracks: a.tracks.reversed.toList()));
      await l.deletePlaylist(b.id);
      await l.deletePlaylist('gone');
      expect(calls, 5);
      await l.close();
      l = await open();
      expect(l.playlists.map((p) => p.id), [c.id, a.id]);
      final back = l.playlist(a.id)!;
      expect((back.title, back.createdAt, back.tracks.map((t) => t.id).join(' ')), ('A', a.createdAt, 'file:x audius:1'));
      expect(l.playlist(b.id), isNull);
    });

    test('takes any number of songs, each once', () async {
      final l = await open();
      final p = await l.createPlaylist('Long');
      final added = await Future.wait([
        for (var i = 0; i < 1000; i++) l.addToPlaylist(p.id, track('audius:${i % 500}', seconds: 9000)),
      ]);
      expect(added.where((x) => x), hasLength(500));
      expect(l.playlist(p.id)!.tracks, hasLength(500));
      expect(l.playlist(p.id)!.tracks.last.id, 'audius:499');
    });

    test('lists handed in or out cannot change it from outside', () async {
      final l = await open();
      final mine = [track('audius:1')];
      final p = await l.createPlaylist('P', tracks: mine);
      mine.add(track('audius:2'));
      expect(l.playlist(p.id)!.tracks, hasLength(1));
      expect(() => l.playlist(p.id)!.tracks.clear(), throwsUnsupportedError);
      expect(() => l.playlists.clear(), throwsUnsupportedError);
    });

    test('one that is gone is not brought back by a late change', () async {
      final l = await open();
      final p = await l.createPlaylist('P');
      await l.deletePlaylist(p.id);
      await expectLater(l.savePlaylist(p), failure(FailureKind.storage));
      await expectLater(l.addToPlaylist(p.id, track('audius:1')), failure(FailureKind.storage));
      expect(l.playlists, isEmpty);
    });

    test('a corrupt file falls back to its backup', () async {
      var l = await open();
      final p = await l.createPlaylist('P');
      await l.addToPlaylist(p.id, track('audius:1'));
      await l.close();
      doc('playlists.json').writeAsStringSync('{"version":1,"items":[garb');
      l = await open();
      expect(l.playlists.single.title, 'P');
      expect(names().where((n) => n.startsWith('playlists.corrupt-')), hasLength(1));
    });
  });

  test('Spotify songs are kept out of everything that lasts', () async {
    final l = await open();
    final s = track('spotify:1'), own = track('audius:1');
    final p = await l.createPlaylist('P', tracks: [own]);
    final m = await l.createMixtape(title: 'M');
    for (final act in <Future<Object?> Function()>[
      () => l.toggleLike(s),
      () => l.addRecent(s),
      () => l.createPlaylist('Q', tracks: [own, s]),
      () => l.addToPlaylist(p.id, s),
      () => l.savePlaylist(p.copyWith(tracks: [s])),
      () => l.saveMixtape(m.copyWith(sideA: [s])),
    ]) {
      await expectLater(act(), failure(FailureKind.storage));
    }
    expect(await l.addToMixtape(m.id, TapeSide.a, s), isFalse);
    expect(l.whyNotOnTape(m.id, TapeSide.a, s), contains('Spotify'));
    final before = l.exportBackup();
    expect(before, isNot(contains('spotify')));
    for (final part in ['liked', 'recent']) {
      final j = jsonDecode(before) as Map<String, dynamic>;
      (j[part] as List).add(s.toJson());
      await expectLater(l.importBackup(jsonEncode(j)), failure(FailureKind.badLink));
    }
    final j = jsonDecode(before) as Map<String, dynamic>;
    (j['playlists'][0]['tracks'] as List).add(s.toJson());
    await expectLater(l.importBackup(jsonEncode(j)), failure(FailureKind.badLink));
    await l.flush();
    expect(l.exportBackup(), before);
    for (final f in dir.listSync().whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('spotify')), reason: f.path);
    }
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
      await expectLater(l.startDownload(t), failure(FailureKind.unavailable));
    });

    test('never changes or deletes them', () async {
      final l = await open();
      final f = song('a.mp3', 'precious');
      final before = f.lastModifiedSync();
      await l.addFiles([f.path]);
      final id = l.files.single.id;
      await l.toggleLike(l.files.single);
      await l.updateFileDuration(id, const Duration(seconds: 5));
      await l.removeDownload(id);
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

  group('downloads', () {
    DownloadStatus status(Library l, String id) => l.download(id).status;

    test('saves the bytes under a safe name and survives reopening', () async {
      const id = r'audius:../..\weird:name?*';
      audius.bodies[id] = [List.filled(10, 1), List.filled(5, 2)];
      var l = await open();
      await l.startDownload(track(id));
      await until(() => status(l, id) == DownloadStatus.done);
      expect(names('audio').single, matches(RegExp(r'^[0-9a-f]{40}\.mp3$')));
      expect(File(l.localPath(id)!).readAsBytesSync(), [...List.filled(10, 1), ...List.filled(5, 2)]);
      expect(l.downloadedBytes, 15);
      await l.startDownload(track(id));
      expect(audius.started, hasLength(1));
      await l.close();

      l = await open();
      expect(l.downloaded.single.id, id);
      expect(l.localPath(id), isNotNull);
      await l.removeDownload(id);
      expect(names('audio'), isEmpty);
      expect([l.downloaded, l.downloadedBytes, status(l, id)], [isEmpty, 0, DownloadStatus.none]);
    });

    test('two at a time, in order, newest first when done', () async {
      final l = await open();
      for (final i in [1, 2, 3, 4]) {
        audius.gates['audius:$i'] = Completer();
        await l.startDownload(track('audius:$i'));
      }
      await until(() => audius.open == 2);
      expect([for (final i in [1, 2, 3, 4]) status(l, 'audius:$i')],
          [DownloadStatus.running, DownloadStatus.running, DownloadStatus.queued, DownloadStatus.queued]);
      for (final i in [1, 2, 3, 4]) {
        audius.gates['audius:$i']!.complete();
        await until(() => status(l, 'audius:$i') == DownloadStatus.done);
      }
      expect(audius.mostOpen, 2);
      expect(audius.started, ['audius:1', 'audius:2', 'audius:3', 'audius:4']);
      expect(l.downloaded.map((t) => t.id), ['audius:4', 'audius:3', 'audius:2', 'audius:1']);
    });

    test('cancelling mid-way leaves nothing behind, and it can start again', () async {
      final l = await open();
      audius.bodies['audius:1'] = [List.filled(10, 1), List.filled(10, 1)];
      audius.gates['audius:1'] = Completer();
      await l.startDownload(track('audius:1'));
      await until(() => l.download('audius:1').progress == 0.5);
      expect(names('audio').single, endsWith('.part'));
      final removing = l.removeDownload('audius:1');
      expect(status(l, 'audius:1'), DownloadStatus.none);
      audius.gates.clear();
      await l.startDownload(track('audius:1'));
      await removing;
      await until(() => status(l, 'audius:1') == DownloadStatus.done);
      expect(names('audio'), hasLength(1));
      expect(l.downloadedBytes, 20);
    });

    test('cancelling a queued item means it never runs', () async {
      final l = await open();
      for (final i in [1, 2, 3]) {
        audius.gates['audius:$i'] = Completer();
        await l.startDownload(track('audius:$i'));
      }
      await l.removeDownload('audius:3');
      audius.gates.forEach((_, g) => g.complete());
      await until(() => l.downloaded.length == 2);
      expect(audius.started, isNot(contains('audius:3')));
    });

    test('short, long and empty answers fail and keep the message', () async {
      var l = await open();
      audius.lengths['audius:short'] = 101;
      audius.lengths['audius:long'] = 99;
      audius.bodies['audius:empty'] = [];
      audius.failures['audius:gone'] = const AppFailure(FailureKind.unavailable, 'This song was removed.');
      audius.failures['audius:odd'] = StateError('secret detail');
      const ids = ['audius:short', 'audius:long', 'audius:empty', 'audius:gone', 'audius:odd'];
      for (final id in ids) {
        await l.startDownload(track(id));
      }
      await until(() => ids.every((id) => status(l, id) == DownloadStatus.failed));
      expect(names('audio'), isEmpty);
      expect(l.downloaded, isEmpty);
      await l.close();
      final before = audius.started.length;
      l = await open();
      expect(l.download('audius:short').error, contains('complete'));
      expect(l.download('audius:gone').error, 'This song was removed.');
      expect(l.download('audius:odd').error, isNot(contains('secret')));
      expect(audius.started.length, before, reason: 'no automatic retry');
      audius.lengths.clear();
      await l.startDownload(track('audius:short'));
      await until(() => status(l, 'audius:short') == DownloadStatus.done);
      expect(l.download('audius:short').error, isNull);
    });

    test('an unannounced length is accepted', () async {
      final l = await open();
      audius.lengths['audius:1'] = 0;
      await l.startDownload(track('audius:1'));
      await until(() => status(l, 'audius:1') == DownloadStatus.done);
      expect(l.downloadedBytes, 100);
    });

    test('a connection that goes quiet fails', () async {
      final l = await open(stall: const Duration(milliseconds: 50));
      audius.gates['audius:1'] = Completer();
      await l.startDownload(track('audius:1'));
      await until(() => status(l, 'audius:1') == DownloadStatus.failed);
      expect(l.download('audius:1').error, contains('stopped responding'));
    });

    test('running and waiting items resume on the next start', () async {
      var l = await open();
      for (final i in [1, 2, 3]) {
        audius.bodies['audius:$i'] = [List.filled(10, 1), List.filled(10, 1)];
        audius.gates['audius:$i'] = Completer();
        await l.startDownload(track('audius:$i'));
      }
      await until(() => audius.open == 2);
      await l.close();
      expect(names('audio'), isEmpty);
      audius.gates.clear();
      l = await open();
      await until(() => l.downloaded.length == 3);
    });

    test('closing at the very moment a download finishes keeps it', () async {
      for (var i = 0; i < 10; i++) {
        final id = 'audius:$i';
        var l = await open();
        await l.startDownload(track(id));
        while (status(l, id) != DownloadStatus.done) {
          await Future<void>.delayed(Duration.zero);
        }
        await l.close();
        final asked = audius.started.length;
        l = await open();
        expect(status(l, id), DownloadStatus.done);
        expect(l.localPath(id), isNotNull);
        await l.close();
        expect(audius.started, hasLength(asked), reason: 'not fetched again');
      }
    });

    test('removing at the very moment a download finishes leaves no file', () async {
      final l = await open();
      for (var i = 0; i < 10; i++) {
        final id = 'audius:$i';
        await l.startDownload(track(id));
        while (status(l, id) != DownloadStatus.done) {
          await Future<void>.delayed(Duration.zero);
        }
        await l.removeDownload(id);
        expect(names('audio'), isEmpty);
      }
    });

    test('leftovers of a crash are cleaned up, other files are not', () async {
      var l = await open();
      await l.startDownload(track('audius:1'));
      await until(() => l.downloaded.length == 1);
      await l.close();
      final audio = p.join(dir.path, 'audio');
      final stray = 'a' * 40;
      for (final n in ['$stray.part', '$stray.mp3', 'my song.mp3']) {
        File(p.join(audio, n)).writeAsStringSync('x');
      }
      l = await open();
      expect(names('audio'), hasLength(2));
      expect(names('audio'), contains('my song.mp3'));
      await l.close();

      // Without a trustworthy list, finished files are left alone.
      File(p.join(audio, '$stray.mp3')).writeAsStringSync('x');
      doc('downloads.json').writeAsStringSync('oops');
      doc('downloads.json.bak').deleteSync();
      await open();
      expect(names('audio'), hasLength(3));
    });

    test('a saved file that vanished is reported and can be fetched again', () async {
      var l = await open();
      await l.startDownload(track('audius:1'));
      await until(() => l.downloaded.length == 1);
      File(l.localPath('audius:1')!).deleteSync();
      expect(l.localPath('audius:1'), isNull);
      await l.close();
      l = await open();
      expect(l.download('audius:1').error, contains('missing'));
      await l.startDownload(track('audius:1'));
      await until(() => l.localPath('audius:1') != null);
    });

    test('refuses what may not be saved', () async {
      final l = await open();
      audius.refused['audius:1'] = 'The artist does not allow downloads.';
      await expectLater(l.startDownload(track('youtube:1')), failure(FailureKind.unavailable));
      await expectLater(l.startDownload(track('other:1')), failure(FailureKind.unavailable));
      await expectLater(l.startDownload(track('audius:1')),
          throwsA(isA<AppFailure>().having((f) => f.message, 'message', 'The artist does not allow downloads.')));
      expect(status(l, 'audius:1'), DownloadStatus.none);
      expect(audius.started, isEmpty);
    });

    test('a resumed item is checked against the rules again', () async {
      var l = await open();
      audius.gates['audius:1'] = Completer();
      await l.startDownload(track('audius:1'));
      await l.close();
      audius.canDownload = false;
      l = await open();
      await until(() => status(l, 'audius:1') == DownloadStatus.failed);
      expect(l.download('audius:1').error, contains('AUDIUS'));
    });

    test('a resumed item is asked about once, and a double tap queues one download', () async {
      var l = await open();
      audius.gates['audius:1'] = Completer();
      await Future.wait([l.startDownload(track('audius:1')), l.startDownload(track('audius:1'))]);
      await until(() => audius.open == 1);
      expect(audius.started, ['audius:1']);
      await l.close();
      audius.asked.clear();
      audius.refused['audius:1'] = 'The artist changed their mind.';
      l = await open();
      await until(() => status(l, 'audius:1') == DownloadStatus.failed);
      expect(audius.asked, ['audius:1']);
      expect(l.download('audius:1').error, 'The artist changed their mind.');
    });

    test('progress is announced a few times a second, not per chunk', () async {
      final l = await open();
      audius.bodies['audius:1'] = [for (var i = 0; i < 2000; i++) List.filled(10, 1)];
      var calls = 0;
      final clock = Stopwatch()..start();
      l.addListener(() => calls++);
      await l.startDownload(track('audius:1'));
      await until(() => status(l, 'audius:1') == DownloadStatus.done);
      expect(calls, lessThanOrEqualTo(4 + clock.elapsedMilliseconds ~/ 200));
    });
  });

  group('backup', () {
    Future<String> sample() async {
      final l = await open();
      await l.toggleLike(track('audius:1', title: 'Песня 🎵'));
      await l.addRecent(track('youtube:2'));
      final m = await l.createMixtape(title: 'Mix');
      await l.addToMixtape(m.id, TapeSide.b, track('audius:1'));
      await l.createPlaylist('List', tracks: [track('audius:1'), track('youtube:2')]);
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
      await l.toggleLike(track('audius:7'));
      await l.setSetting('skin', 1);
      await l.importBackup(json);
      expect(l.liked.map((t) => t.id), ['audius:7', 'audius:1']);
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
        (j) => (j['liked'] as List).add({'id': 'audius:3'}),
        (j) => j['mixtapes'][0]['b'][0]['ms'] = 1800001,
        (j) => j['settings']['x'] = [1],
        (j) => j['playlists'] = 'none',
        (j) => j['playlists'][0]['id'] = '',
        (j) => (j['playlists'][0]['tracks'] as List).add({'id': 'audius:3'}),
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
