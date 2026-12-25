import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/spotify/doorway.dart';
import 'package:soundlounge/spotify/spotify_account.dart';
import 'package:soundlounge/spotify/spotify_link.dart';
import 'package:soundlounge/spotify/vault.dart';

import 'fakes.dart';

void main() {
  late FakeSpotify spotify;
  late MemorySecrets secrets;
  late Directory dir;
  late DateTime now;
  final accounts = <SpotifyAccount>[];

  setUp(() async {
    spotify = FakeSpotify();
    await spotify.start();
    secrets = MemorySecrets();
    dir = Directory(p.join((await Directory.systemTemp.createTemp('soundlounge_spotify')).path, 'spotify'));
    now = DateTime(2026, 5, 4);
  });
  tearDown(() async {
    for (final a in accounts) {
      a.stopUpdate();
      await a.engine.dispose();
    }
    accounts.clear();
    await spotify.stop();
    await dir.parent.delete(recursive: true);
  });

  SpotifyAccount make({Future<bool> Function(Uri)? browser}) {
    final a = SpotifyAccount(
      dir: dir,
      secrets: secrets,
      doorway: LoopbackDoorway.new,
      launch: browser ?? spotify.browser,
      accounts: spotify.accounts,
      api: spotify.api,
      now: () => now,
      pace: Duration.zero,
    );
    accounts.add(a);
    return a;
  }

  /// Signed in, with everything brought over unless something stops it.
  Future<SpotifyAccount> linked() async {
    final a = make();
    await a.open();
    await a.setClientId(clientId);
    await a.signIn();
    await a.update();
    return a;
  }

  List<Map<String, Object?>> many(int n, [String prefix = 's']) => [for (var i = 0; i < n; i++) songJson('$prefix$i')];
  int asked(String path) => spotify.asked.where((a) => a.split('@').first == path).length;
  Matcher failure(FailureKind kind) => throwsA(isA<AppFailure>()
      .having((f) => f.kind, 'kind', kind)
      .having((f) => f.message, 'message', matches(RegExp(r'^[A-Z].+\.$'))));

  group('sign-in', () {
    test('uses PKCE without a secret and only the scopes it needs', () async {
      final a = await linked();
      expect(a.isLinked, isTrue);
      expect(a.userName, 'Sam Example');
      final q = spotify.authorize;
      expect(q['response_type'], 'code');
      expect(q['code_challenge_method'], 'S256');
      expect(q['code_challenge'], hasLength(43));
      expect(Uri.parse(q['redirect_uri']!).host, '127.0.0.1');
      expect(Uri.parse(q['redirect_uri']!).path, '/callback');
      expect(q['scope'], isNot(contains('modify-private')));
      final form = spotify.tokenForms.single;
      expect(form['code_verifier']!.length, inInclusiveRange(43, 128));
      expect(form.keys, isNot(contains('client_secret')));
    });

    test('an answer with the wrong state is turned away and the wait goes on', () async {
      var visits = 0;
      final a = make(browser: (page) async {
        visits++;
        final back = Uri.parse(page.queryParameters['redirect_uri']!);
        final wrong = await http.get(back.replace(queryParameters: {'code': 'evil', 'state': 'guess'}));
        expect(wrong.statusCode, 400);
        expect((await http.get(back.replace(path: '/other'))).statusCode, 404);
        expect(spotify.tokenForms, isEmpty);
        return spotify.browser(page);
      });
      await a.open();
      await a.setClientId(clientId);
      await a.signIn();
      expect(visits, 1);
      expect(a.isLinked, isTrue);
      expect(spotify.tokenForms.single['code'], 'a-code');
    });

    test('refusing at Spotify, or cancelling here, just ends it', () async {
      var a = make(browser: (p) => spotify.browser(p, error: 'access_denied'));
      await a.open();
      await a.setClientId(clientId);
      await a.signIn();
      expect(a.isLinked, isFalse);

      a = make(browser: (_) async => true);
      await a.open();
      final waiting = a.signIn();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(a.signingIn, isTrue);
      a.cancelSignIn();
      await waiting;
      expect(a.signingIn, isFalse);
      expect(a.isLinked, isFalse);
    });

    test('a second sign-in replaces a forgotten one', () async {
      var go = false;
      final a = make(browser: (p) async => go ? await spotify.browser(p) : true);
      await a.open();
      await a.setClientId(clientId);
      final first = a.signIn();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      go = true;
      await a.signIn();
      await first;
      expect(a.isLinked, isTrue);
    });

    test('says what is wrong with a client id, a browser, or Spotify', () async {
      final a = make(browser: (_) async => false);
      await a.open();
      await expectLater(a.setClientId('hello'), failure(FailureKind.unknown));
      await a.setClientId(' ${clientId.toUpperCase()} ');
      await expectLater(a.signIn(), failure(FailureKind.unknown));
      final b = make();
      await b.open();
      expect(b.clientId, clientId.toUpperCase());
      await expectLater(b.signIn(), failure(FailureKind.blocked), reason: 'Spotify does not know this id');
      expect(b.isLinked, isFalse);
    });
  });

  group('tokens', () {
    test('one refresh serves everybody, and the replaced refresh token is kept', () async {
      final a = await linked();
      now = now.add(const Duration(hours: 2));
      await Future.wait([a.search('a'), a.search('b'), a.search('c')]);
      expect(spotify.tokenForms.where((f) => f['grant_type'] == 'refresh_token'), hasLength(1));
      expect(secrets.all['spotify.tokens'], contains('refresh-2'));

      final b = make();
      await b.open();
      now = now.add(const Duration(hours: 2));
      expect(await b.search('again'), isNotEmpty);
      expect(secrets.all['spotify.tokens'], contains('refresh-3'));
    });

    test('a token that Spotify turns down is refreshed once', () async {
      final a = await linked();
      spotify.access = 'changed';
      expect(await a.search('x'), hasLength(14));
      spotify.before = (_, _) => answer(401, {'error': {'status': 401, 'message': 'no'}});
      final before = spotify.tokenForms.length;
      await expectLater(a.search('x'), failure(FailureKind.needsVerification));
      expect(spotify.tokenForms.length, before + 1);
    });

    test('trouble at Spotify keeps the sign-in, a withdrawn one ends it', () async {
      final a = await linked();
      now = now.add(const Duration(hours: 2));
      spotify.beforeToken = (_) => answer(503);
      await expectLater(a.search('x'), failure(FailureKind.unavailable));
      spotify.beforeToken = (_) => answer(429, null, {'retry-after': '20'});
      await expectLater(a.search('x'), failure(FailureKind.rateLimited));
      spotify.offline = true;
      await expectLater(a.search('x'), failure(FailureKind.offline));
      expect(a.isLinked, isTrue);
      expect(secrets.all, contains('spotify.tokens'));

      spotify.offline = false;
      spotify.beforeToken = (_) => answer(400, {'error': 'invalid_grant'});
      var told = 0;
      a.addListener(() => told++);
      await expectLater(a.search('x'), failure(FailureKind.needsVerification));
      expect(a.isLinked, isFalse);
      expect(told, greaterThan(0));
      expect(secrets.all, isNot(contains('spotify.tokens')));
    });
  });

  group('bringing lists over', () {
    test('songs, playlists in order and recent songs, without podcasts and local files', () async {
      spotify.liked = [songJson('a'), songJson('pod', type: 'episode'), songJson('mine', local: true), null, songJson('b')];
      spotify.recent = [songJson('x'), songJson('y'), songJson('x')];
      spotify.lists = [
        FakeList('one', [songJson('c'), songJson('a'), songJson('c'), songJson('l', local: true)]),
        FakeList('followed', many(3), owner: 'other'),
        FakeList('together', many(2, 't'), owner: 'other', collaborative: true),
        FakeList('shut', many(2), owner: 'other', collaborative: true, closed: true),
        FakeList('empty', []),
      ];
      final a = await linked();
      expect(a.trouble, isNull);
      expect(a.updatedAt, now);
      expect([for (final t in await a.liked()) t.id], ['spotify:a', 'spotify:b']);
      expect([for (final t in await a.recent()) t.nativeId], ['x', 'y']);
      expect([for (final t in await a.playlistSongs('one')) t.nativeId], ['c', 'a', 'c']);
      expect([for (final l in a.playlists) l.id], ['one', 'followed', 'together', 'shut', 'empty']);
      expect([for (final l in a.playlists) l.shared], [true, false, true, false, true]);
      expect([for (final l in a.playlists) l.arrived], [true, false, true, false, true]);
      expect(asked('/playlists/followed/items'), 0);
      expect(a.skipped, 4);

      final t = (await a.liked()).first;
      expect(t.artist, 'Marlo Finch, Oona Vale');
      expect(t.artUrl, endsWith('a-300'));
      expect(t.link, 'https://open.spotify.com/track/a');
    });

    test('the older field names are understood', () async {
      spotify
        ..oldNames = true
        ..lists = [FakeList('one', many(3))];
      final a = await linked();
      expect(await a.playlistSongs('one'), hasLength(3));
    });

    test('5,000 liked songs and 200 playlists', () async {
      spotify.liked = many(5000);
      spotify.lists = [for (var i = 0; i < 200; i++) FakeList('p$i', many(20, 'p$i'))];
      final seen = <String>{};
      final a = make();
      a.addListener(() => seen.add(a.progress?.what ?? ''));
      await a.open();
      await a.setClientId(clientId);
      await a.signIn();
      await a.update();
      expect(a.trouble, isNull);
      final liked = await a.liked();
      expect(liked, hasLength(5000));
      expect(liked.last.nativeId, 's4999');
      expect(a.playlists.where((l) => l.arrived), hasLength(200));
      expect(seen, containsAll(['liked songs', 'playlist 200 of 200']));
      expect(a.progress, isNull);

      // Nothing changed, so a second look is cheap.
      spotify.asked.clear();
      await a.update();
      expect(spotify.asked, hasLength(lessThan(12)));
      expect(await a.liked(), hasLength(5000));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('carries on where it was after losing the connection', () async {
      spotify.liked = many(400);
      spotify.before = (path, q) {
        if (path == '/me/tracks' && q['offset'] == '250') spotify.offline = true;
        return null;
      };
      final a = await linked();
      // The answer to that page still came; the next one did not.
      expect(a.trouble!.kind, FailureKind.offline);
      expect(a.updatedAt, isNull);

      spotify
        ..offline = false
        ..before = null
        ..asked.clear();
      final b = make(); // even after a restart
      await b.open();
      await b.update();
      expect(b.trouble, isNull);
      expect(spotify.asked.where((s) => s.startsWith('/me/tracks')), ['/me/tracks@300', '/me/tracks@350']);
      expect([for (final t in await b.liked()) t.nativeId], [for (var i = 0; i < 400; i++) 's$i']);
    });

    test('starts a list again when it changed in between', () async {
      spotify.liked = many(200);
      spotify.before = (path, q) => path == '/me/tracks' && q['offset'] == '100' ? answer(400) : null;
      final a = await linked();
      expect(a.trouble, isNotNull);
      spotify
        ..before = null
        ..liked = [songJson('new'), ...spotify.liked];
      await a.update();
      final got = await a.liked();
      expect(got, hasLength(201));
      expect(got.first.nativeId, 'new');
    });

    test('waits out a short break, and stops for a long one', () async {
      spotify.liked = many(60);
      var asked429 = 0;
      spotify.before = (path, q) =>
          path == '/me/tracks' && asked429++ == 0 ? answer(429, null, {'retry-after': '1'}) : null;
      var rested = false;
      final a = make();
      a.addListener(() => rested |= a.progress?.resting ?? false);
      await a.open();
      await a.setClientId(clientId);
      await a.signIn();
      // The clock of the test does not move by itself.
      final clock = Timer.periodic(const Duration(milliseconds: 100), (_) => now = now.add(const Duration(milliseconds: 100)));
      await a.update();
      clock.cancel();
      expect(a.trouble, isNull);
      expect(rested, isTrue);
      expect(await a.liked(), hasLength(60));

      spotify.liked = many(70, 'z');
      spotify.before = (path, _) => path == '/me/tracks' ? answer(429, null, {'retry-after': '7200'}) : null;
      await a.update();
      expect(a.trouble!.kind, FailureKind.rateLimited);
      expect(a.trouble!.message, contains('3 hours'));
      final n = spotify.asked.length;
      await expectLater(a.search('x'), failure(FailureKind.rateLimited));
      expect(spotify.asked, hasLength(n), reason: 'nothing is sent during the break');
      now = now.add(const Duration(hours: 3));
      spotify.before = null;
      expect(await a.search('x'), isNotEmpty);
    });

    test('stopping keeps what is there and does not start again by itself', () async {
      spotify.lists = [for (var i = 0; i < 30; i++) FakeList('p$i', many(5))];
      final a = make();
      await a.open();
      await a.setClientId(clientId);
      await a.signIn();
      void stopAtTen() {
        if (a.playlists.where((l) => l.arrived).length == 10) a.stopUpdate();
      }

      a.addListener(stopAtTen);
      await a.update();
      a.removeListener(stopAtTen);
      expect(a.trouble, isNull);
      expect(a.progress, isNull);
      final n = a.playlists.where((l) => l.arrived).length;
      expect(n, inInclusiveRange(10, 11));
      final requests = spotify.asked.length;
      await a.refreshIfOld();
      expect(spotify.asked, hasLength(requests));
      await a.update();
      expect(a.playlists.where((l) => l.arrived), hasLength(30));
      expect(asked('/playlists/p3/items'), 1);
    });

    test('changed playlists are fetched again, removed ones are deleted', () async {
      final one = FakeList('one', many(2)), two = FakeList('two', many(3));
      spotify.lists = [one, two];
      final a = await linked();
      final files = dir.listSync().length;
      one
        ..songs = many(4)
        ..snapshot = 's2';
      spotify.lists = [one];
      await a.update();
      expect(await a.playlistSongs('one'), hasLength(4));
      expect(await a.playlistSongs('two'), isEmpty);
      expect(dir.listSync().length, files - 1);
    });

    test('refreshes after a day, and drops everything after thirty', () async {
      spotify.liked = many(3);
      await linked();
      spotify.asked.clear();
      now = now.add(const Duration(hours: 20));
      var a = make();
      await a.open();
      await a.refreshIfOld();
      expect(spotify.asked, isEmpty);
      expect(await a.liked(), hasLength(3));

      now = now.add(const Duration(hours: 5));
      spotify.liked = many(4);
      a = make();
      await a.open();
      await a.update();
      expect(await a.liked(), hasLength(4));

      now = now.add(const Duration(days: 31));
      spotify.offline = true;
      a = make();
      await a.open();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await a.update();
      expect(a.likedCount, 0);
      expect(await a.liked(), isEmpty);
      expect(a.isLinked, isTrue);
    });

    test('another account does not inherit the lists', () async {
      spotify.liked = many(3);
      final a = await linked();
      spotify
        ..user = 'other'
        ..liked = [];
      await a.update();
      expect(a.likedCount, 0);
      expect(await a.liked(), isEmpty);
    });

    test('search gives at most twenty songs, ten at a time', () async {
      final a = await linked();
      spotify.asked.clear();
      expect(await a.search('x'), hasLength(14));
      expect(spotify.asked, ['/search@0', '/search@10']);
    });
  });

  group('what is on the disk', () {
    test('is unreadable without the key, and refuses to be swapped', () async {
      spotify.liked = [songJson('a', name: 'Harbour lights')];
      spotify.lists = [FakeList('one', many(1))];
      await linked();
      for (final f in dir.listSync().cast<File>()) {
        final text = latin1.decode(f.readAsBytesSync());
        expect(text, isNot(contains('Harbour')));
        expect(text, isNot(contains('tracks')));
      }
      final v = Vault(dir, MemorySecrets()..all.addAll(secrets.all));
      expect(await v.read('liked'), isNotNull);
      final files = {for (final f in dir.listSync().cast<File>()) f.path: f.readAsBytesSync()};
      for (final f in files.keys) {
        File(f).writeAsBytesSync(files.values.firstWhere((b) => b != files[f]));
      }
      expect(await v.read('liked'), isNull);
      expect(await Vault(dir, MemorySecrets()).read('index'), isNull);
    });

    test('disconnecting deletes all of it, also in the middle of an update', () async {
      spotify.liked = many(300);
      final a = await linked();
      expect(dir.existsSync(), isTrue);
      await a.disconnect();
      expect(a.isLinked, isFalse);
      expect(a.likedCount, 0);
      expect(a.playlists, isEmpty);
      expect(dir.existsSync(), isFalse);
      expect(secrets.all.keys, ['spotify.clientId']);
      await expectLater(a.search('x'), failure(FailureKind.needsVerification));

      spotify.lists = [for (var i = 0; i < 40; i++) FakeList('p$i', many(5))];
      final arrived = Completer<void>();
      a.addListener(() {
        if (a.playlists.any((l) => l.arrived) && !arrived.isCompleted) arrived.complete();
      });
      await a.signIn();
      await arrived.future;
      await a.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(dir.existsSync(), isFalse);
      expect(a.progress, isNull);
      expect(a.playlists, isEmpty);
      expect(a.likedCount, 0);
      expect(secrets.all.keys, ['spotify.clientId']);
    });
  });

  test('links open in the app first, then in the browser', () async {
    final opened = <String>[];
    final a = make(browser: (u) async {
      opened.add('$u');
      return u.scheme == 'https';
    });
    expect(await a.openInSpotify(Uri.parse('https://open.spotify.com/track/abc')), isTrue);
    expect(opened, ['spotify:track:abc', 'https://open.spotify.com/track/abc']);
    expect(Uri.parse(spotifyDesktopAddress).host, '127.0.0.1');
    opened.clear();
    await a.openInSpotify(Uri.https('open.spotify.com', '/search/100% me?'));
    expect(opened.first, 'spotify:search:100%25%20me%3F');
    opened.clear();
    expect(await a.openInSpotify(Uri.parse('file:///etc/passwd')), isFalse);
    expect(opened, isEmpty);
  });

  test('locked secure storage is said, and opened again later', () async {
    await linked();
    final a = make();
    secrets.locked = true;
    await a.open();
    expect((a.isReady, a.trouble?.kind), (false, FailureKind.storage));
    secrets.locked = false;
    await a.refreshIfOld();
    expect((a.isReady, a.trouble, a.isLinked, a.userName), (true, null, true, 'Sam Example'));
  });
}
