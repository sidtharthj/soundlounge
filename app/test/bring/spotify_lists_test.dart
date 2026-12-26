import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phonl/bring/doorway.dart';
import 'package:phonl/bring/spotify_lists.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/models.dart';

import '../source/fakes.dart';

const token = 'BQ-very-secret', code = 'code-secret';

/// No failure may carry the sign-in along, wherever it is looked for.
Matcher says(FailureKind kind, [Object? words]) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', kind)
    .having((f) => f.message, 'message', words ?? matches(RegExp(r'^[A-Z].+\.$')))
    .having((f) => '$f ${f.cause}', 'text', isNot(anyOf(contains(token), contains(code)))));

/// A doorway without a network. [arrive] is the browser coming back.
class FakeDoorway implements Doorway {
  final _in = StreamController<Uri>();
  bool closed = false;
  void arrive(Uri u) => _in.add(u);
  @override
  Future<Uri> open() async => Uri.parse(spotifyDesktopAddress);
  @override
  Future<Uri> arrival(bool Function(Uri uri) expected) => _in.stream.firstWhere(expected);
  @override
  Future<void> close() async {
    closed = true;
    unawaited(_in.close());
  }
}

Map<String, Object?> song(String id, {String type = 'track', bool local = false, List<String> by = const ['Marlo Finch']}) => {
      'id': local ? null : id,
      'name': 'Song $id',
      'type': type,
      'is_local': local,
      'duration_ms': 181000,
      'artists': [for (final a in by) {'name': a}],
    };

void main() {
  late FakeHost host;
  late DateTime now;
  late List<Duration> waits;
  late List<SignInTask> shown;
  late List<FakeDoorway> doors;
  late http.Response Function(http.Request r) exchange, api;

  /// What the browser brings back besides the state. Null when the user never comes back.
  Map<String, String>? back;

  setUp(() {
    now = DateTime(2026, 5, 4);
    waits = [];
    shown = [];
    doors = [];
    back = {'code': code};
    exchange = (_) => json({'access_token': token, 'expires_in': 3600, 'refresh_token': 'refresh'});
    api = (_) => json({'items': <Object?>[], 'total': 0});
    host = FakeHost((r) {
      if (r.url.host == 'accounts.spotify.com') return exchange(r);
      expect(r.url.host, 'api.spotify.com');
      expect(r.headers['Authorization'], 'Bearer $token');
      return api(r);
    });
  });

  Future<bool> browser(Uri page) async {
    if (back case final b?) {
      final to = Uri.parse(page.queryParameters['redirect_uri']!);
      doors.last.arrive(to.replace(queryParameters: {'state': page.queryParameters['state']!, ...b}));
    }
    return true;
  }

  SpotifyLists make({
    Future<bool> Function(Uri)? open,
    Doorway Function()? doorway,
    Duration patience = const Duration(minutes: 5),
    http.Client? client,
  }) =>
      SpotifyLists(
        clientId: 'id',
        doorway: doorway ?? () => (doors..add(FakeDoorway())).last,
        openBrowser: open ?? browser,
        client: client ?? host.client,
        patience: patience,
        now: () => now,
        wait: (d) async {
          waits.add(d);
          now = now.add(d);
        },
      );
  Future<SpotifyLists> signedIn() async {
    final s = make();
    expect(await s.signIn(shown.add), isTrue);
    host.requests.clear();
    return s;
  }

  /// Answers a list in pages, as Spotify does.
  http.Response paged(http.Request r, List<Object?> all) {
    final q = r.url.queryParameters, from = int.parse(q['offset']!), limit = int.parse(q['limit']!);
    expect(limit, 50);
    return json({
      'items': all.skip(from).take(limit).toList(),
      'total': all.length,
      'next': 'https://evil.example/v1/more?offset=${from + limit}',
    });
  }

  group('signing in', () {
    test('uses PKCE without a secret and only asks to read lists', () async {
      final s = make();
      expect(s.signedIn, isFalse);
      expect(await s.signIn(shown.add), isTrue);
      expect(s.signedIn, isTrue);
      expect(s.service, 'Spotify');
      final page = shown.single.page, q = page.queryParameters;
      expect(shown.single.code, isNull);
      expect('${page.origin}${page.path}', 'https://accounts.spotify.com/authorize');
      expect(q['response_type'], 'code');
      expect(q['code_challenge_method'], 'S256');
      expect(q['code_challenge'], hasLength(43));
      expect(q['redirect_uri'], spotifyDesktopAddress);
      expect(q['scope'], 'playlist-read-private playlist-read-collaborative user-library-read');
      final form = host.requests.single.bodyFields;
      expect(host.requests.single.followRedirects, isFalse);
      expect(form['code_verifier']!.length, inInclusiveRange(43, 128));
      expect(form.keys, isNot(contains('client_secret')));
      expect(doors.single.closed, isTrue);
      now = now.add(const Duration(hours: 1));
      expect(s.signedIn, isFalse);
      await expectLater(s.lists(), says(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.'));
    });

    test('a refusal ends it without a fuss', () async {
      back = {'error': 'access_denied'};
      final s = make();
      expect(await s.signIn(shown.add), isFalse);
      expect(host.requests, isEmpty);
      back = {'error': 'server_error'};
      await expectLater(s.signIn(shown.add), says(FailureKind.blocked));
    });

    test('cancelling ends it at once', () async {
      back = null;
      final s = make();
      final going = s.signIn(shown.add);
      await pumpEventQueue();
      expect(shown, hasLength(1));
      s.cancel();
      expect(await going, isFalse);
      expect(doors.single.closed, isTrue);
      s.cancel(); // nothing to cancel is fine

      // Also when the browser never even opens.
      final stuck = make(open: (_) => Completer<bool>().future);
      final waiting = stuck.signIn(shown.add);
      await pumpEventQueue();
      stuck.cancel();
      expect(await waiting, isFalse);
    });

    test('a second sign-in replaces a forgotten one', () async {
      back = null;
      final s = make();
      final first = s.signIn(shown.add);
      await pumpEventQueue();
      back = {'code': code};
      expect(await s.signIn(shown.add), isTrue);
      expect(await first, isFalse);
      expect(s.signedIn, isTrue);
    });

    test('says what is wrong', () async {
      await expectLater(make(open: (_) async => false).signIn(shown.add), says(FailureKind.unknown));
      await expectLater(make(open: (p) async => throw StateError('$p $code')).signIn(shown.add), says(FailureKind.unknown));
      await expectLater(make(doorway: () => throw const SocketException(code)).signIn(shown.add), says(FailureKind.offline));
      for (final (answer, kind) in [
        (json({'error': 'invalid_grant', 'error_description': code}, 400), FailureKind.needsVerification),
        (json({'error': 'invalid_client'}, 400), FailureKind.blocked),
        (json({'error': 'other'}, 400), FailureKind.unknown),
        (json({'token': token}), FailureKind.unknown),
        (http.Response('<html>$token', 200), FailureKind.unknown),
        (json({}, 503), FailureKind.unavailable),
        (json({}, 429), FailureKind.rateLimited),
      ]) {
        exchange = (_) => answer;
        final s = make();
        await expectLater(s.signIn(shown.add), says(kind));
        expect(s.signedIn, isFalse);
      }
      exchange = (_) => throw http.ClientException('sent $code');
      await expectLater(make().signIn(shown.add), says(FailureKind.offline));
      back = null;
      await expectLater(make(patience: const Duration(milliseconds: 20)).signIn(shown.add), says(FailureKind.needsVerification));
      expect(doors.every((d) => d.closed), isTrue);
    });

    test('forgetting drops the token', () async {
      final s = await signedIn();
      await s.forget();
      expect(s.signedIn, isFalse);
      await expectLater(s.lists(), says(FailureKind.needsVerification));
      expect(host.requests, isEmpty);
      s.close();
    });
  });

  group('the way back on this computer', () {
    test('turns a wrong state away and lets the right one in', () async {
      Uri? home;
      final s = make(
        doorway: LoopbackDoorway.new,
        open: (page) async {
          home = Uri.parse(page.queryParameters['redirect_uri']!);
          final wrong = await http.get(home!.replace(queryParameters: {'code': 'evil', 'state': 'guess'}));
          expect(wrong.statusCode, 400);
          expect(wrong.body, contains('older sign-in'));
          expect((await http.get(Uri.parse('$home?state=%FF%zz'))).statusCode, 400);
          expect((await http.get(home!.replace(path: '/favicon.ico'))).statusCode, 404);
          expect((await http.post(home!)).statusCode, 404);
          expect(host.requests, isEmpty);
          final right = await http.get(home!.replace(queryParameters: {'code': code, 'state': page.queryParameters['state']!}));
          expect(right.statusCode, 200);
          expect(right.body, allOf(contains('PhonL'), isNot(contains(code))));
          return true;
        },
      );
      expect(await s.signIn(shown.add), isTrue);
      expect((home!.host, home!.path), ('127.0.0.1', '/callback'));
      expect(host.requests.single.bodyFields['code'], code);
      expect(host.requests.single.bodyFields['redirect_uri'], '$home');
      await expectLater(http.get(home!), throwsA(isA<http.ClientException>()), reason: 'it is shut afterwards');
    });

    test('a caller who never finishes does not keep the sign-in waiting', () async {
      final d = LoopbackDoorway(), home = await d.open();
      final waiting = d.arrival((u) => u.queryParameters['state'] == 'right');
      final rude = await Socket.connect('127.0.0.1', home.port);
      rude.write('POST /callback HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 1000000\r\n\r\n');
      await rude.flush();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect((await http.get(home.replace(queryParameters: {'state': 'right'}))).statusCode, 200);
      expect((await waiting.timeout(const Duration(seconds: 5))).queryParameters['state'], 'right');
      rude.destroy();
      await d.close();
    });

    test('takes another port when the usual one is taken, and ends when it is closed', () async {
      final a = LoopbackDoorway(), b = LoopbackDoorway();
      final one = await a.open(), two = await b.open();
      expect(two.port, isNot(one.port));
      expect(two.path, '/callback');
      final waiting = expectLater(b.arrival((_) => true), throwsStateError);
      await b.close();
      await waiting;
      await a.close();
    });
  });

  group('playlists', () {
    test('liked songs first, then every page of the user\'s own', () async {
      Map<String, Object?> list(String id, {String owner = 'me', bool shared = false, String songs = 'items'}) => {
            'id': id, 'name': 'List $id', 'collaborative': shared, 'owner': {'id': owner}, songs: {'total': 4}, //
          };
      final all = [
        list('one'),
        list('followed', owner: 'other'),
        list('together', owner: 'other', shared: true),
        null,
        {...list('x'), 'id': '../me'},
        for (var i = 0; i < 60; i++) list('p$i', songs: 'tracks'),
      ];
      final s = await signedIn();
      api = (r) => r.url.path == '/v1/me' ? json({'id': 'me'}) : paged(r, all);
      final got = await s.lists();
      expect([for (final l in got) l.id], ['liked', 'one', 'together', for (var i = 0; i < 60; i++) 'p$i']);
      expect((got.first.title, got.first.count), ('Liked on Spotify', null));
      expect((got[1].title, got[1].count, got.last.count), ('List one', 4, 4));
      expect([for (final r in host.requests) '${r.url}'], [
        'https://api.spotify.com/v1/me',
        'https://api.spotify.com/v1/me/playlists?limit=50&offset=0',
        'https://api.spotify.com/v1/me/playlists?limit=50&offset=50',
      ], reason: 'the links in the answers are not followed');
    });
  });

  group('songs', () {
    const mine = AccountList(id: 'one', title: 'Mine');

    test('come in order and without podcasts, files and withdrawn songs', () async {
      final all = [
        {'item': song('a', by: ['Marlo Finch', 'Oona Vale', 'Third'])},
        {'item': song('pod', type: 'episode')},
        {'item': song('file', local: true)},
        {'item': null},
        null,
        {'item': {...song('gone'), 'name': ''}},
        {'track': song('b', by: [])},
        {'item': song('a')},
        for (var i = 0; i < 110; i++) {'item': song('s$i')},
      ];
      final s = await signedIn(), heard = <int>[];
      api = (r) {
        expect(r.url.path, '/v1/playlists/one/items');
        return paged(r, all);
      };
      final got = await s.songs(mine, progress: heard.add);
      expect(got.title, 'Mine');
      expect(got.leftOut, 5);
      expect([for (final x in got.songs) x.title], ['Song a', 'Song b', 'Song a', for (var i = 0; i < 110; i++) 'Song s$i']);
      final a = got.songs.first;
      expect((a.artist, a.duration, a.videoId, a.track), ('Marlo Finch, Oona Vale', const Duration(seconds: 181), null, null));
      expect(got.songs[1].artist, '');
      expect(heard, [45, 95, 113]);
    });

    test('liked songs have their own address', () async {
      final s = await signedIn();
      api = (r) {
        expect(r.url.path, '/v1/me/tracks');
        return paged(r, [{'track': song('a')}]);
      };
      expect((await s.songs(const AccountList(id: 'liked', title: 'Liked on Spotify'))).songs, hasLength(1));
      host.requests.clear();
      await expectLater(s.songs(const AccountList(id: '../me', title: 'x')), says(FailureKind.unavailable));
      expect(host.requests, isEmpty);
    });

    test('starts again when the list changed in between', () async {
      final s = await signedIn();
      var all = [for (var i = 0; i < 80; i++) {'item': song('s$i')}];
      api = (r) {
        final answer = paged(r, all);
        if (host.requests.length == 1) all = [{'item': song('new')}, ...all];
        return answer;
      };
      final got = await s.songs(mine);
      expect(got.songs, hasLength(81));
      expect(got.songs.first.title, 'Song new');
      expect(got.leftOut, 0);
    });

    test('waits out a short break, and says so when it is a long one', () async {
      final s = await signedIn();
      http.Response busy(String after) => http.Response('', 429, headers: {'retry-after': after});
      var n = 0;
      api = (r) => n++ == 0 ? busy('30') : paged(r, [{'item': song('a')}]);
      expect((await s.songs(mine)).songs, hasLength(1));
      expect(waits, [const Duration(seconds: 30)]);
      api = (_) => busy('31');
      await expectLater(s.songs(mine), says(FailureKind.rateLimited));
      expect(waits, hasLength(1));
      api = (_) => busy('7200');
      await expectLater(s.songs(mine), says(FailureKind.rateLimited, contains('3 hours')));
      api = (_) => busy('1');
      await expectLater(s.songs(mine), says(FailureKind.rateLimited), reason: 'not for ever');
      expect(waits, hasLength(6));
    });

    test('says what is wrong', () async {
      final s = await signedIn();
      http.Response no(int status, String message) => json({'error': {'status': status, 'message': '$message $token'}}, status);
      for (final (answer, kind, words) in [
        (no(403, 'Forbidden'), FailureKind.blocked, null),
        (no(403, 'Premium required'), FailureKind.blocked, contains('Premium')),
        (http.Response('User not registered in the Developer Dashboard', 403), FailureKind.blocked, contains('user management')),
        (no(404, 'Not found'), FailureKind.unavailable, null),
        (no(500, 'Oops'), FailureKind.unavailable, null),
        (redirect('https://evil.example/'), FailureKind.unavailable, null),
        (http.Response('<html>$token', 200), FailureKind.unknown, null),
        (json({'total': 3}), FailureKind.unknown, null),
      ]) {
        api = (_) => answer;
        await expectLater(s.songs(mine), says(kind, words));
      }
      api = (_) => throw http.ClientException('sent $token');
      await expectLater(s.songs(mine), says(FailureKind.offline));
      api = (_) => json({'id': null});
      await expectLater(s.lists(), says(FailureKind.unknown));
      expect(s.signedIn, isTrue);
      api = (_) => no(401, 'The access token expired');
      await expectLater(s.songs(mine), says(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.'));
      expect(s.signedIn, isFalse);
    });

    test('refuses an answer without end', () async {
      final s = make(client: MockClient.streaming((r, _) async => r.url.path == '/api/token'
          ? http.StreamedResponse(Stream.value('{"access_token":"$token"}'.codeUnits), 200)
          : http.StreamedResponse(Stream.fromIterable(List.filled(9, List.filled(1024 * 1024, 32))), 200)));
      await s.signIn(shown.add);
      await expectLater(s.songs(mine), says(FailureKind.unknown, contains('far too much')));
    });
  });
}
