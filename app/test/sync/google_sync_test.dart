import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/data/local_library.dart';
import 'package:phonl/sync/drive.dart';
import 'package:phonl/sync/google_sync.dart';
import 'package:phonl/sync/pass_store.dart';

import 'fake_google.dart';

Track yt(int n) => Track(id: 'youtube:${'$n'.padLeft(11, '0')}', title: 'Song $n', artist: 'Band', duration: const Duration(seconds: 200));

/// A device with a real library on disk.
class Device {
  Device(this.google, this.dir);
  final FakeGoogle google;
  final Directory dir;
  late LocalLibrary lib;
  late GoogleSync sync;
  DateTime? clock;

  Future<void> open() async {
    lib = await LocalLibrary.open(dir: Directory(p.join(dir.path, 'library')));
    sync = GoogleSync(
      library: lib,
      cloud: GoogleDrive(clientId: 'id', clientSecret: 'secret', client: google.client, wait: (_) async {}, now: () => clock ?? DateTime.now()),
      dir: Directory(p.join(dir.path, 'sync')),
      now: () => clock ?? DateTime.now(),
      settle: const Duration(milliseconds: 60),
      every: const Duration(hours: 1),
    );
    await sync.start();
  }

  Future<void> close() async {
    sync.dispose();
    await lib.close();
  }

  Future<void> signIn() async {
    expect(await sync.signIn((_) {}), isTrue);
    await sync.now();
    expect(sync.state.value.trouble, null);
  }

  List<int> get liked => [for (final t in lib.liked) int.parse(t.nativeId)];
  File file(String name) => File(p.join(dir.path, 'sync', name));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late FakeGoogle google;
  late Device pc, phone;
  final open = <Device>[];

  Future<Device> device(String name) async {
    final d = Device(google, Directory(p.join(root.path, name)));
    await d.open();
    open.add(d);
    return d;
  }

  Future<void> meet() async {
    for (final d in [pc, phone, pc]) {
      await d.sync.now();
      expect(d.sync.state.value.trouble, null);
    }
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('phonl_sync');
    google = FakeGoogle();
    pc = await device('pc');
    phone = await device('phone');
  });
  tearDown(() async {
    for (final d in open) {
      await d.close();
    }
    open.clear();
    root.deleteSync(recursive: true);
  });

  test('two devices come together and stay so', () async {
    await pc.lib.toggleLike(yt(1));
    final m = await pc.lib.createMixtape(title: 'Mix', songs: [yt(1), yt(2)]);
    await phone.lib.toggleLike(yt(3));
    await pc.signIn();
    await phone.signIn();
    await meet();
    expect(pc.liked.toSet(), {1, 3});
    expect(phone.lib.mixtape(m.id)!.songs, [yt(1), yt(2)]);
    expect(google.files, hasLength(2));
    expect(pc.sync.state.value.email, 'mina@example.org');
    expect(pc.sync.state.value.last, isNotNull);

    // Without a connection. The phone is first to change something and last to send it.
    google.offline = true;
    await phone.lib.deleteMixtape(m.id);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await pc.lib.addToMixtape(m.id, TapeSide.a, yt(9));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    google.offline = false;
    await meet();
    expect(phone.lib.mixtape(m.id)?.sideA, contains(yt(9)), reason: 'worked on after it was deleted');
    await pc.lib.toggleLike(yt(1));
    await meet();
    expect(phone.liked, [3]);
  });

  test('a round without news writes and reads nothing', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await phone.signIn();
    await meet();
    google.requests.clear();
    await meet();
    expect({for (final r in google.requests) '${r.method} ${r.url.path}'}, {'GET /drive/v3/files'});
  });

  test('a change goes out by itself, and what comes in does not go round in circles', () async {
    await pc.signIn();
    await phone.signIn();
    await meet();
    google.requests.clear();
    await pc.lib.toggleLike(yt(5));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(google.asked('PATCH', '/upload'), hasLength(1));
    await phone.sync.now();
    expect(phone.liked, [5]);
    await pc.sync.now();
    google.requests.clear();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(google.requests, isEmpty);
  });

  test('after a restart it goes on, and what was deleted meanwhile stays deleted', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await phone.signIn();
    await meet();
    await pc.lib.toggleLike(yt(1));
    await pc.lib.toggleLike(yt(2));
    await pc.close();
    await pc.open();
    expect(pc.sync.state.value.on, isTrue);
    expect(pc.sync.state.value.email, 'mina@example.org');
    await meet();
    expect([pc.liked, phone.liked], [[2], [2]]);
    expect(google.files, hasLength(2));
  });

  test('a damaged library on one device deletes nothing on the others', () async {
    await pc.lib.toggleLike(yt(1));
    final m = await pc.lib.createMixtape(title: 'Mix', songs: [yt(1), yt(2)]);
    await pc.signIn();
    await phone.signIn();
    await meet();
    for (final how in ['damaged', 'gone', 'older copy']) {
      await pc.close();
      for (final name in ['liked', 'mixtapes']) {
        for (final end in ['', '.bak', '.tmp']) {
          final f = File(p.join(pc.dir.path, 'library', '$name.json$end'));
          if (!f.existsSync() || how == 'older copy' && end == '.bak') continue;
          how == 'gone' ? f.deleteSync() : f.writeAsStringSync('{{{');
        }
      }
      await pc.open();
      // Even when it is closed again before there was a round, by when the file looks fine.
      await pc.lib.flush();
      await pc.close();
      await pc.open();
      await meet();
      expect(phone.liked, [1], reason: how);
      expect(phone.lib.mixtape(m.id)?.songs, hasLength(2), reason: how);
      expect(pc.liked, [1], reason: how);
      expect(pc.lib.mixtapes, hasLength(1), reason: how);
    }
  });

  test('a pass that ran out is renewed, quietly', () async {
    await pc.signIn();
    google
      ..expire()
      ..requests.clear();
    await pc.lib.toggleLike(yt(1));
    await pc.sync.now();
    expect(pc.sync.state.value.trouble, null);
    expect(google.asked('POST', '/token').single.bodyFields['grant_type'], 'refresh_token');
  });

  test('when Google ends the sign-in it says so, asks nothing more, and later goes on without losing a deletion', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await phone.signIn();
    await meet();
    google.revoke();
    await pc.sync.now();
    expect(pc.sync.state.value.mustSignIn, isTrue);
    google.requests.clear();
    await pc.lib.toggleLike(yt(1));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(google.requests, isEmpty);
    await pc.signIn();
    expect(pc.sync.state.value.mustSignIn, isFalse);
    await phone.signIn();
    await meet();
    expect(phone.liked, isEmpty);
  });

  test('another account starts anew and gets nothing deleted', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    google
      ..revoke()
      ..account = 'noor';
    google.drives['noor'] = [];
    await pc.sync.now();
    await pc.signIn();
    expect(pc.liked, [1]);
    expect([google.drives['mina']!.length, google.drives['noor']!.length], [1, 1]);
    expect(pc.sync.state.value.email, 'noor@example.org');
  });

  test('without a connection nothing is lost, and it says so', () async {
    await pc.signIn();
    google.offline = true;
    await pc.lib.toggleLike(yt(1));
    await pc.sync.now();
    expect(pc.sync.state.value.trouble!.kind, FailureKind.offline);
    expect(pc.sync.state.value.mustSignIn, isFalse);
    google.offline = false;
    await phone.signIn();
    await meet();
    expect(phone.liked, [1]);
  });

  test('says what is wrong at Google', () async {
    await pc.signIn();
    for (final (answer, kind, words) in [
      (FakeGoogle.failure(403, 'storageQuotaExceeded'), FailureKind.storage, 'full'),
      (FakeGoogle.failure(403, 'accessNotConfigured'), FailureKind.blocked, 'Drive API is not switched on'),
      (FakeGoogle.failure(403, 'userRateLimitExceeded'), FailureKind.rateLimited, 'break'),
      (FakeGoogle.failure(500, 'x'), FailureKind.unavailable, 'Google Drive'),
      (http.Response('<html>', 200), FailureKind.unknown, 'could not read'),
    ]) {
      google.broken = answer;
      await pc.sync.now();
      expect(pc.sync.state.value.trouble!.kind, kind);
      expect(pc.sync.state.value.trouble!.message, contains(words));
    }
    google.broken = null;
    await pc.sync.now();
    expect(pc.sync.state.value.trouble, null);
  });

  test('a lost answer to an upload does not make it a stranger to itself', () async {
    await pc.signIn();
    google.losesAnswer = true;
    await pc.lib.toggleLike(yt(1));
    await pc.sync.now();
    expect(pc.sync.state.value.trouble, isNotNull);
    await pc.sync.now();
    expect(pc.sync.state.value.trouble, null);
    expect(google.files, hasLength(1));
    // Neither does closing the app in between.
    google.losesAnswer = true;
    await pc.lib.toggleLike(yt(2));
    await pc.sync.now();
    await pc.close();
    await pc.open();
    await pc.sync.now();
    expect(google.files, hasLength(1));
  });

  test('two computers with the same copied folder notice it and become two', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await pc.close();
    final twin = Directory(p.join(root.path, 'twin'));
    for (final f in pc.dir.listSync(recursive: true).whereType<File>()) {
      File(p.join(twin.path, p.relative(f.path, from: pc.dir.path)))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(f.readAsBytesSync());
    }
    await pc.open();
    final other = await device('twin');
    await pc.lib.toggleLike(yt(2));
    await other.lib.toggleLike(yt(3));
    for (final d in [pc, other, pc, other, pc]) {
      await d.sync.now();
    }
    expect(google.files, hasLength(2));
    expect(pc.liked.toSet(), {1, 2, 3});
    expect(other.liked, pc.liked);
  });

  test('damaged copies and those of a newer version are left alone, the rest goes on', () async {
    await phone.lib.toggleLike(yt(7));
    await phone.signIn();
    google.drives['mina']!.addAll([
      StoredFile('bad', 'phonl-bad.json.gz', utf8.encode('nonsense'), google.clock),
      StoredFile('empty', 'phonl-empty.json.gz', const [], google.clock),
      StoredFile('bomb', 'phonl-bomb.json.gz', gzip.encode(List.filled(60 * 1024 * 1024, 32)), google.clock),
      StoredFile('other', 'something else', utf8.encode('x'), google.clock),
      StoredFile('newer', 'phonl-newer.json.gz', gzip.encode(utf8.encode('{"app":"phonl-sync","version":9}')), google.clock),
    ]);
    await pc.signIn();
    expect(pc.liked, [7]);
    expect(pc.sync.state.value.newer, isTrue);
    expect(google.files, hasLength(7));
  });

  test('files nobody has touched for months go, once what is in them is here too', () async {
    await phone.lib.toggleLike(yt(7));
    await phone.signIn();
    google
      ..clock = google.clock.add(const Duration(days: 200))
      ..files.add(StoredFile('newer', 'phonl-newer.json.gz', gzip.encode(utf8.encode('{"app":"phonl-sync","version":9}')), DateTime.utc(2020)));
    await pc.signIn();
    expect(pc.liked, [7]);
    expect(google.files.map((f) => f.id), hasLength(2), reason: 'the one that cannot be read stays');
    // It comes back as if nothing had happened.
    await phone.lib.toggleLike(yt(8));
    await meet();
    expect(pc.liked, [8, 7]);
  });

  test('every file is found, on however many pages', () async {
    google.pageSize = 1;
    final all = [pc, phone, await device('c'), await device('d')];
    for (final (i, d) in all.indexed) {
      await d.lib.toggleLike(yt(i));
      await d.signIn();
    }
    await pc.sync.now();
    expect(pc.liked.toSet(), {0, 1, 2, 3});
  });

  test('stopping here leaves everything where it is, and Google is not asked to end it for the others', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await phone.signIn();
    google.requests.clear();
    await phone.sync.signOut();
    expect(google.requests, isEmpty);
    expect(phone.sync.state.value.on, isFalse);
    expect(Directory(p.join(phone.dir.path, 'sync')).listSync(), isEmpty);
    expect([phone.liked, google.files.length], [[1], 2]);
    await phone.close();
    await phone.open();
    expect(phone.sync.state.value.on, isFalse);
    await pc.sync.now();
    expect(pc.sync.state.value.trouble, null);
  });

  test('stopping in the middle of a round leaves no trace of it', () async {
    await phone.lib.toggleLike(yt(1));
    await phone.signIn();
    final reached = Completer<void>(), go = Completer<void>();
    google.before = (r) async {
      if (r.url.queryParameters['alt'] == 'media') {
        reached.complete();
        await go.future;
      }
    };
    expect(await pc.sync.signIn((_) {}), isTrue);
    await reached.future;
    await pc.sync.signOut();
    go.complete();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect([pc.liked, google.files.length, pc.sync.state.value.on, pc.sync.state.value.busy], [<int>[], 1, false, false]);
    expect(pc.file('sync.json').existsSync(), isFalse);
  });

  test('deleting it at Google leaves nothing there and everything here', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await pc.sync.deleteCopies();
    expect([google.files.length, pc.liked, pc.sync.state.value.on], [0, [1], false]);
  });

  test('refusing or cancelling changes nothing', () async {
    google.refuses = true;
    SignInTask? task;
    expect(await pc.sync.signIn((t) => task = t), isFalse);
    expect([task!.code, '${task!.page}'], ['ABCD-EFGH', 'https://www.google.com/device']);
    expect(pc.sync.state.value.on, isFalse);
    expect(pc.file('pass').existsSync(), isFalse);
  });

  test('notes that came along without the sign-in are dropped', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await pc.close();
    pc.file('pass').deleteSync();
    await pc.open();
    expect(pc.sync.state.value.on, isFalse);
    expect(pc.file('sync.json').existsSync(), isFalse);
  });

  test('the last change goes out while the app closes, but never holds it up', () async {
    await pc.signIn();
    await phone.signIn();
    await pc.lib.toggleLike(yt(4));
    await pc.sync.finish(const Duration(seconds: 3));
    await phone.sync.now();
    expect(phone.liked, [4]);

    await pc.lib.toggleLike(yt(5));
    google.before = (_) => Completer<void>().future;
    final watch = Stopwatch()..start();
    await pc.sync.finish(const Duration(milliseconds: 100));
    expect(watch.elapsedMilliseconds, lessThan(2000));
    google.before = null;
  });

  test('settings that belong to a kind of device or to this one stay there', () async {
    await pc.lib.setSetting('skin', 3);
    await pc.lib.setSetting('volume', 0.2);
    await pc.lib.setSetting('level_wheel', 9);
    await pc.lib.setSetting('account.windows', true);
    await pc.lib.setSetting('window.place', 'x');
    await pc.signIn();
    await phone.signIn();
    expect(phone.lib.setting('skin', 0), 3);
    expect(phone.lib.setting('level_wheel', 0), 9, reason: 'both are computers here');
    expect(phone.lib.setting('volume', 1.0), 1.0);
    final text = utf8.decode(gzip.decode(google.files.first.bytes));
    for (final word in ['account', 'window.', '"volume"']) {
      expect(text, isNot(contains(word)));
    }
    expect(text, contains('computer.level_wheel'));
  });

  test('a song of one\'s own on a mixtape plays from the same file here', () async {
    final a = File(p.join(root.path, 'one', 'Band - Own.mp3'))..createSync(recursive: true), b = File(p.join(root.path, 'two', 'Band - Own.mp3'));
    b.createSync(recursive: true);
    await pc.lib.addFiles([a.path]);
    final m = await pc.lib.createMixtape(title: 'Mix', songs: pc.lib.files);
    await pc.signIn();
    await phone.signIn();
    final far = phone.lib.mixtape(m.id)!.songs.single;
    expect([far.link, phone.lib.localPath(far.id)], [null, null]);
    await phone.lib.addFiles([b.path]);
    expect(phone.lib.localPath(far.id), b.path);
    await meet();
    expect(pc.lib.mixtape(m.id)!.songs.single.link, a.path, reason: 'still knows where its own is');
  });

  test('the sign-in is not readable on the disk, and nothing else holds it', () async {
    await pc.signIn();
    final store = PassStore(Directory(p.join(pc.dir.path, 'sync')));
    final pass = await store.read();
    expect(pass, startsWith('pass-'));
    for (final f in pc.dir.listSync(recursive: true).whereType<File>()) {
      expect(latin1.decode(f.readAsBytesSync()).contains(pass!), isFalse, reason: f.path);
    }
    pc.file('pass').writeAsStringSync('from another computer');
    expect(await store.read(), null);
  }, skip: !Platform.isWindows);

  test('a round that comes to its end after closing leaves no trace, so nothing looks deleted later', () async {
    await pc.signIn();
    await phone.signIn();
    await meet();
    await phone.lib.toggleLike(yt(6));
    await phone.sync.now();
    final reached = Completer<void>(), go = Completer<void>();
    google.before = (r) async {
      if (r.url.queryParameters['alt'] == 'media' && !reached.isCompleted) {
        reached.complete();
        await go.future;
      }
    };
    unawaited(pc.sync.now());
    await reached.future;
    await pc.sync.finish(const Duration(milliseconds: 50));
    await pc.lib.close();
    go.complete();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    google.before = null;
    pc.sync.dispose();
    await pc.open();
    await meet();
    expect([pc.liked, phone.liked], [[6], [6]]);
  });

  test('what could not be saved in the library is not noted as being there', () async {
    await pc.signIn();
    await phone.signIn();
    await meet();
    await phone.lib.toggleLike(yt(6));
    await phone.sync.now();
    // A folder where the library wants to write: every save fails.
    final liked = p.join(pc.dir.path, 'library', 'liked.json');
    final block = Directory('$liked.tmp')..createSync();
    await pc.sync.now();
    expect(pc.sync.state.value.trouble!.kind, FailureKind.storage);
    await pc.sync.now();
    expect(pc.sync.state.value.trouble!.kind, FailureKind.storage, reason: 'nothing differs in memory, but it is still not saved');
    // It is ended just now.
    pc.sync.dispose();
    try {
      await pc.lib.close();
    } on AppFailure {
      // as expected
    }
    block.deleteSync();
    await pc.open();
    await meet();
    expect([pc.liked, phone.liked], [[6], [6]]);
  });

  test('a file held by another program does not make it forget anything', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await phone.signIn();
    await meet();
    for (final name in ['pass', 'sync.json']) {
      await pc.close();
      final held = await pc.file(name).open(mode: FileMode.append);
      await held.lock(FileLock.blockingExclusive);
      await pc.open();
      expect(pc.sync.state.value.on, isTrue, reason: name);
      expect(pc.sync.state.value.trouble!.kind, FailureKind.storage, reason: name);
      expect(pc.sync.state.value.mustSignIn, isFalse, reason: name);
      await pc.lib.toggleLike(yt(1));
      await held.unlock();
      await held.close();
      await meet();
      expect(phone.liked, isEmpty, reason: 'taken back while $name was held');
      await pc.lib.toggleLike(yt(1));
      await meet();
      expect(phone.liked, [1]);
    }
  }, skip: !Platform.isWindows, timeout: const Timeout(Duration(minutes: 1)));

  test('how far a song has played is no reason to sync', () async {
    await pc.signIn();
    google.requests.clear();
    for (final (key, value) in [('volume', 0.4), ('player', 'x'), ('window.place', 'y'), ('onTop', true)]) {
      await pc.lib.setSetting(key, value);
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(google.requests, isEmpty);
    await pc.lib.setSetting('skin', 2);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(google.requests, isNotEmpty);
  });

  test('while it is being deleted at Google no round puts it back', () async {
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    google.before = (r) async {
      if (r.method == 'DELETE') {
        await pc.lib.toggleLike(yt(2));
        unawaited(pc.sync.now());
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    };
    final round = pc.sync.now();
    await pc.sync.deleteCopies();
    await round;
    google.before = null;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect([google.files.length, pc.sync.state.value.on, pc.liked.length], [0, false, 2]);
  });

  test('when deleting does not work it goes on as before', () async {
    await pc.signIn();
    google.offline = true;
    await expectLater(pc.sync.deleteCopies(), throwsA(isA<AppFailure>()));
    google.offline = false;
    expect(pc.sync.state.value.on, isTrue);
    await pc.lib.toggleLike(yt(1));
    await pc.sync.now();
    await phone.signIn();
    expect(phone.liked, [1]);
  });

  test('says when a copy was left out, does not fetch it again, and an oversized one is only left out', () async {
    google.drives['mina'] = [
      StoredFile('bad', 'phonl-bad.json.gz', utf8.encode('nonsense'), google.clock),
      StoredFile('huge', 'phonl-huge.json.gz', List.filled(GoogleDrive.maxFile + 1, 1), google.clock),
    ];
    await pc.signIn();
    expect([pc.sync.state.value.damaged, pc.sync.state.value.sure], [true, true]);
    google.requests.clear();
    await pc.sync.now();
    expect(pc.sync.state.value.damaged, isTrue);
    expect(google.requests.where((r) => r.url.queryParameters['alt'] == 'media'), isEmpty);
  });

  test('a clock far beyond this century does not shut a device out', () async {
    pc.clock = DateTime(9999);
    await pc.lib.toggleLike(yt(1));
    await pc.signIn();
    await phone.signIn();
    await meet();
    await pc.close();
    await pc.open();
    await phone.lib.toggleLike(yt(1));
    await meet();
    expect([pc.liked, phone.liked], [<int>[], <int>[]]);
  });
}
