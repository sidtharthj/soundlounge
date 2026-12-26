import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phonl/bring/google_lists.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/models.dart';

import '../source/fakes.dart';

const token = 'ya29.very-secret', device = 'device-secret', secret = 'client-secret';

/// No failure may carry the sign-in along, wherever it is looked for.
Matcher says(FailureKind kind, [Object? words]) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', kind)
    .having((f) => f.message, 'message', words ?? matches(RegExp(r'^[A-Z].+\.$')))
    .having((f) => '$f ${f.cause}', 'text', isNot(anyOf(contains(token), contains(device), contains(secret)))));

http.Response reason(int status, String reason) => json({
      'error': {
        'code': status,
        'errors': [{'reason': reason}],
      },
    }, status);

String vid(int n) => 'v${'$n'.padLeft(10, '0')}';

Map<String, Object?> video(String id,
        {String title = 'Song', String channel = 'Band', String length = 'PT3M', String live = 'none', String? kind = '10'}) =>
    {
      'id': id,
      'snippet': {'title': title, 'channelTitle': channel, 'liveBroadcastContent': live, 'categoryId': ?kind},
      'contentDetails': {'duration': length},
    };

void main() {
  late FakeHost host;
  late DateTime now;
  late List<Duration> waits;
  late List<SignInTask> shown;

  /// What the token address answers, one after the other. The last one stays.
  late List<Object> polls;
  late Map<String, Object?> code;
  late http.Response Function(http.Request r) api;

  final agreed = json({'access_token': token, 'expires_in': 3599, 'refresh_token': 'refresh', 'scope': 's'});
  http.Response error(String e, int status) => json({'error': e, 'error_description': 'x $device $token'}, status);

  setUp(() {
    now = DateTime(2026, 5, 4);
    waits = [];
    shown = [];
    polls = [agreed];
    code = {
      'device_code': device,
      'user_code': 'GQVQ-JKEC',
      'verification_url': 'https://www.google.com/device',
      'expires_in': 1800,
      'interval': 5,
    };
    api = (_) => json({'items': <Object?>[]});
    host = FakeHost((r) {
      switch ('${r.url.host}${r.url.path}') {
        case 'oauth2.googleapis.com/device/code':
          return json(code);
        case 'oauth2.googleapis.com/token':
          final next = polls.length > 1 ? polls.removeAt(0) : polls.first;
          return next is http.Response ? next : throw next;
        case 'oauth2.googleapis.com/revoke':
          return json({});
      }
      expect(r.url.host, 'www.googleapis.com');
      expect(r.headers['Authorization'], 'Bearer $token');
      return api(r);
    });
  });

  GoogleLists make({http.Client? client, Future<void> Function(Duration)? wait, Duration? timeout}) => GoogleLists(
        clientId: 'id',
        clientSecret: secret,
        client: client ?? host.client,
        timeout: timeout ?? const Duration(seconds: 20),
        now: () => now,
        wait: wait ??
            (d) async {
              waits.add(d);
              now = now.add(d);
            },
      );
  Future<GoogleLists> signedIn() async {
    final g = make();
    expect(await g.signIn(shown.add), isTrue);
    host.requests.clear();
    waits.clear();
    return g;
  }

  List<http.Request> asked(String path) => host.requests.where((r) => r.url.path.endsWith(path)).toList();

  group('signing in', () {
    test('shows the code and asks no faster than told', () async {
      polls = [error('authorization_pending', 428), error('slow_down', 403), error('authorization_pending', 428), agreed];
      final g = make();
      expect(g.signedIn, isFalse);
      expect(await g.signIn(shown.add), isTrue);
      expect(g.signedIn, isTrue);
      expect(g.service, 'YouTube');
      expect(shown.single.code, 'GQVQ-JKEC');
      expect('${shown.single.page}', 'https://www.google.com/device');
      expect([for (final w in waits) w.inSeconds], [5, 5, 10, 10]);
      expect(host.requests.first.bodyFields, {'client_id': 'id', 'scope': 'https://www.googleapis.com/auth/youtube.readonly'});
      expect(asked('/token').last.bodyFields, {
        'client_id': 'id',
        'client_secret': secret,
        'device_code': device,
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      });
      expect(host.requests.every((r) => !r.followRedirects && r.url.isScheme('https')), isTrue);
      now = now.add(const Duration(hours: 1));
      expect(g.signedIn, isFalse);
      await expectLater(g.lists(), says(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.'));
    });

    test('sends the user only to a page of Google', () async {
      for (final (given, page) in [
        ('https://google.com/device', 'https://google.com/device'),
        ('https://accounts.google.com/d', 'https://accounts.google.com/d'),
        ('http://www.google.com/device', 'https://www.google.com/device'),
        ('https://evilgoogle.com/device', 'https://www.google.com/device'),
        ('https://google.com.evil.org/', 'https://www.google.com/device'),
        ('https://google.com@evil.org/', 'https://www.google.com/device'),
        (null, 'https://www.google.com/device'),
      ]) {
        code['verification_url'] = given;
        await make().signIn(shown.add);
        expect('${shown.last.page}', page, reason: '$given');
      }
    });

    test('a refusal ends it without a fuss', () async {
      polls = [error('access_denied', 403)];
      final g = make();
      expect(await g.signIn(shown.add), isFalse);
      expect(g.signedIn, isFalse);
    });

    test('cancelling ends it at once, also during a wait', () async {
      final started = Completer<void>(), never = Completer<void>();
      final g = make(wait: (_) {
        started.complete();
        return never.future;
      });
      final going = g.signIn(shown.add);
      await started.future;
      g.cancel();
      expect(await going, isFalse);
      never.complete();
      await pumpEventQueue();
      expect(asked('/token'), isEmpty);
      expect(g.signedIn, isFalse);
      g.cancel(); // nothing to cancel is fine
    });

    test('an agreement that comes after cancelling is given back', () async {
      final answer = Completer<http.Response>(), polled = Completer<void>(), forms = <String, Map<String, String>>{};
      final g = make(client: MockClient((r) {
        forms[r.url.path] = r.bodyFields;
        if (r.url.path == '/token') {
          polled.complete();
          return answer.future;
        }
        return Future.value(json(code));
      }));
      final going = g.signIn(shown.add);
      await polled.future;
      g.cancel();
      expect(await going, isFalse);
      answer.complete(agreed);
      await pumpEventQueue();
      expect(g.signedIn, isFalse);
      expect(forms['/revoke'], {'token': token});
    });

    test('a second sign-in replaces the first', () async {
      final gate = Completer<void>();
      var n = 0;
      final g = make(wait: (_) => n++ == 0 ? gate.future : Future.value());
      final first = g.signIn(shown.add);
      await pumpEventQueue();
      expect(await g.signIn(shown.add), isTrue);
      expect(await first, isFalse);
      gate.complete();
      await pumpEventQueue();
      expect(g.signedIn, isTrue);
    });

    test('a code runs out, by the clock or because Google says so', () async {
      const words = 'The code has run out, so start again.';
      polls = [error('authorization_pending', 428)];
      code['expires_in'] = 60;
      await expectLater(make().signIn(shown.add), says(FailureKind.needsVerification, words));
      expect(asked('/token'), hasLength(12));
      for (final e in ['expired_token', 'invalid_grant']) {
        polls = [error(e, 400)];
        await expectLater(make().signIn(shown.add), says(FailureKind.needsVerification, words));
      }
    });

    test('network trouble while waiting does not end it', () async {
      polls = [
        const SocketException('gone'),
        http.ClientException('$token $device'),
        const HandshakeException('cut off'),
        json({}, 503),
        agreed,
      ];
      expect(await make().signIn(shown.add), isTrue);
      expect(asked('/token'), hasLength(5));

      polls = [const SocketException('gone')];
      await expectLater(make().signIn(shown.add), says(FailureKind.needsVerification), reason: 'but not for ever');
    });

    test('says what is wrong', () async {
      const key = 'Google does not know this app\'s key.';
      polls = [error('invalid_client', 401)];
      await expectLater(make().signIn(shown.add), says(FailureKind.blocked, key));
      polls = [error('org_internal', 403)];
      await expectLater(make().signIn(shown.add), says(FailureKind.blocked));
      polls = [json({'token_type': 'Bearer', 'x': token})];
      await expectLater(make().signIn(shown.add), says(FailureKind.unknown));

      Future<bool> start(FutureOr<http.Response> Function(http.Request) f) => make(client: MockClient((r) async => f(r))).signIn(shown.add);
      await expectLater(start((_) => error('invalid_client', 401)), says(FailureKind.blocked, key));
      await expectLater(start((_) => json({'error_code': 'rate_limit_exceeded'}, 403)), says(FailureKind.rateLimited));
      await expectLater(start((_) => json({}, 500)), says(FailureKind.unavailable));
      await expectLater(start((_) => http.Response('<html>', 200)), says(FailureKind.unknown));
      await expectLater(start((_) => throw http.ClientException(device)), says(FailureKind.offline));
      await expectLater(start((_) => throw StateError(secret)), says(FailureKind.unknown));
    });

    test('forgetting tells Google and drops the token, whatever Google says', () async {
      var g = await signedIn();
      await g.forget();
      expect(host.requests.single.url, Uri.parse('https://oauth2.googleapis.com/revoke'));
      expect(host.requests.single.bodyFields, {'token': token});
      expect(g.signedIn, isFalse);
      await g.forget();
      expect(host.requests, hasLength(1));
      await expectLater(g.lists(), says(FailureKind.needsVerification));

      g = make(client: MockClient((r) async => switch (r.url.path) {
            '/device/code' => json(code),
            '/token' => agreed,
            _ => throw http.ClientException(token),
          }));
      await g.signIn(shown.add);
      await g.forget();
      expect(g.signedIn, isFalse);
      g.close();
    });
  });

  group('playlists', () {
    test('liked videos first, then every page', () async {
      final g = await signedIn();
      api = (r) {
        final q = r.url.queryParameters, second = q['pageToken'] == 'two';
        expect(r.url.path, '/youtube/v3/playlists');
        expect([q['part'], q['mine'], q['maxResults']], ['snippet,contentDetails', 'true', '50']);
        return json({
          'nextPageToken': ?(second ? null : 'two'),
          'items': [
            {'id': second ? 'PL2' : 'PL1', 'snippet': {'title': second ? ' ' : 'Rain\u0000y'}, 'contentDetails': {'itemCount': 7}},
            {'id': 'PL1', 'snippet': {'title': 'again'}},
            'nonsense',
          ],
        });
      };
      final lists = await g.lists();
      expect([for (final l in lists) (l.id, l.title, l.count)],
          [('LL', 'Liked on YouTube', null), ('PL1', 'Rain y', 7), ('PL2', 'Untitled', 7)]);
    });

    test('stops after twenty pages, and when the pages go in circles', () async {
      final g = await signedIn();
      var n = 0;
      api = (_) => json({'nextPageToken': 'p${n++}', 'items': <Object?>[]});
      await g.lists();
      expect(n, 20);
      host.requests.clear();
      api = (_) => json({'nextPageToken': 'same', 'items': <Object?>[]});
      await g.lists();
      expect(host.requests, hasLength(2));
    });

    test('somebody without a channel still has liked songs', () async {
      final g = await signedIn();
      api = (_) => reason(404, 'channelNotFound');
      expect([for (final l in await g.lists()) l.id], ['LL']);
    });
  });

  group('songs', () {
    /// A playlist of [ids], and what YouTube knows about some of them.
    http.Response Function(http.Request) shelf(List<String> ids, Map<String, Map<String, Object?>> known) => (r) {
          final q = r.url.queryParameters;
          if (r.url.path.endsWith('/videos')) {
            final wanted = q['id']!.split(',');
            expect(wanted.length, lessThanOrEqualTo(50));
            // In another order, as the interface promises none.
            return json({'items': [for (final id in wanted.reversed) ?known[id]]});
          }
          expect(q['part'], 'snippet,contentDetails,status');
          final from = int.parse(q['pageToken'] ?? '0'), to = from + 50;
          return json({
            if (to < ids.length) 'nextPageToken': '$to',
            'items': [for (final id in ids.skip(from).take(50)) {'contentDetails': {'videoId': id}}],
          });
        };

    test('come in order, page by page, each with all that is needed to play it', () async {
      final g = await signedIn(), ids = [for (var i = 0; i < 120; i++) vid(i)], heard = <int>[];
      ids[60] = vid(3); // twice in the list
      api = shelf(ids, {for (final id in ids) id: video(id, title: 'T $id', channel: 'Band - Topic', length: 'PT1H2M3S')});
      final got = await g.songs(const AccountList(id: 'PL1', title: 'Mine'), progress: heard.add);
      expect(got.title, 'Mine');
      expect(got.leftOut, 0);
      expect([for (final s in got.songs) s.videoId], ids);
      expect(heard, [50, 100, 120]);
      final s = got.songs.first, t = s.track!;
      expect((s.title, s.artist, s.duration), ('T ${ids[0]}', 'Band', const Duration(hours: 1, minutes: 2, seconds: 3)));
      expect((t.id, t.title, t.artist, t.duration), ('youtube:${ids[0]}', s.title, s.artist, s.duration));
      expect(t.link, 'https://www.youtube.com/watch?v=${ids[0]}');
      expect(t.artUrl, contains(ids[0]));
      expect(asked('/playlistItems').first.url.queryParameters['playlistId'], 'PL1');
    });

    test('leaves out what is gone, live, empty or no video', () async {
      final g = await signedIn();
      final ids = [for (var i = 0; i < 6; i++) vid(i), 'a,b'];
      api = shelf(ids, {
        ids[1]: video(ids[1], live: 'live', length: 'P0D'),
        ids[2]: video(ids[2], live: 'upcoming'),
        ids[3]: video(ids[3], length: 'PT0S'),
        ids[4]: video(ids[4], kind: '24'),
        ids[5]: video(ids[5], kind: null, title: '', channel: ''),
      });
      final own = await g.songs(const AccountList(id: 'PL1', title: 'Mine'));
      expect([for (final s in own.songs) s.videoId], [ids[4], ids[5]]);
      expect((own.songs.last.title, own.songs.last.artist), ('Untitled', 'Unknown artist'));
      expect(own.leftOut, 5);
      final liked = await g.songs(const AccountList(id: 'LL', title: 'Liked on YouTube'));
      expect([for (final s in liked.songs) s.videoId], [ids[5]], reason: 'only music among the liked videos');
      expect(liked.leftOut, 6);
    });

    test('an empty playlist asks for no videos, and an endless one ends', () async {
      final g = await signedIn();
      final none = await g.songs(const AccountList(id: 'PL1', title: 'Mine'));
      expect((none.songs.length, none.leftOut), (0, 0));
      expect(asked('/videos'), isEmpty);

      final ids = [for (var i = 0; i < 6000; i++) vid(i)];
      api = shelf(ids, {for (final id in ids) id: video(id)});
      expect((await g.songs(const AccountList(id: 'PL1', title: 'Mine'))).songs, hasLength(5000));
    });
  });

  group('trouble', () {
    const list = AccountList(id: 'PL1', title: 'Mine');

    test('says what is wrong', () async {
      final g = await signedIn();
      for (final (status, why, kind, words) in [
        (403, 'quotaExceeded', FailureKind.rateLimited, 'YouTube has had enough requests from this app for today, so try again tomorrow.'),
        (403, 'rateLimitExceeded', FailureKind.rateLimited, 'YouTube has had enough requests from this app for today, so try again tomorrow.'),
        (403, 'accessNotConfigured', FailureKind.blocked, 'The YouTube Data API is not switched on in the Google project.'),
        (403, 'playlistItemsNotAccessible', FailureKind.blocked, null),
        (404, 'playlistNotFound', FailureKind.unavailable, null),
        (429, 'other', FailureKind.rateLimited, null),
        (302, 'moved', FailureKind.unavailable, null),
      ]) {
        api = (_) => reason(status, why);
        await expectLater(g.songs(list), says(kind, words), reason: why);
      }
      api = (_) => http.Response('<html> $token', 200);
      await expectLater(g.lists(), says(FailureKind.unknown));
      api = (_) => throw http.ClientException('sent $token');
      await expectLater(g.lists(), says(FailureKind.offline));
      api = (_) => throw FormatException('Invalid header', 'Bearer $token');
      await expectLater(g.lists(), says(FailureKind.unknown));
      expect(g.signedIn, isTrue);
    });

    test('a sign-in that Google ended is over', () async {
      final g = await signedIn();
      api = (_) => reason(401, 'authError');
      await expectLater(g.lists(), says(FailureKind.needsVerification, 'The sign-in has run out, so sign in again.'));
      expect(g.signedIn, isFalse);
    });

    test('a stumble at YouTube is asked about once more', () async {
      final g = await signedIn();
      var n = 0;
      api = (_) => n++ == 0 ? json({}, 500) : json({'items': <Object?>[]});
      expect(await g.lists(), hasLength(1));
      api = (_) => json({}, 500);
      host.requests.clear();
      await expectLater(g.lists(), says(FailureKind.unavailable));
      expect(host.requests, hasLength(2));
    });

    test('refuses an answer without end, and one that never comes', () async {
      final flood = MockClient.streaming(
          (r, _) async => http.StreamedResponse(Stream.fromIterable(List.filled(9, List.filled(1024 * 1024, 32))), 200));
      await expectLater(make(client: flood).signIn(shown.add), says(FailureKind.unknown, 'Google sent far too much, so the answer was not used.'));
      final silent = MockClient((_) => Completer<http.Response>().future);
      await expectLater(make(client: silent, timeout: const Duration(milliseconds: 20)).signIn(shown.add), says(FailureKind.offline));
    });
  });

  group('the official search', () {
    test('asks for songs that can be played here, and gets their lengths', () async {
      api = (r) => r.url.path.endsWith('/search')
          ? json({
              'items': [
                for (final id in [vid(1), vid(2), 'bad id']) {'id': {'videoId': id}},
                {'id': {'channelId': 'x'}},
              ],
            })
          : json({'items': [video(vid(2), title: 'B', length: 'PT2M'), video(vid(1), title: 'A')]});
      final g = make();
      expect(g.canLook, isFalse);
      await g.signIn(shown.add);
      expect(g.canLook, isTrue);
      final found = await g.look('Marlo Finch Last bus home');
      expect([for (final t in found) (t.title, t.duration.inSeconds)], [('A', 180), ('B', 120)]);
      final q = asked('/search').single.url.queryParameters;
      expect((q['q'], q['type'], q['videoEmbeddable']), ('Marlo Finch Last bus home', 'video', 'true'));
      expect((await g.videos({vid(1), vid(2), vid(3)})).keys, unorderedEquals([vid(1), vid(2)]));
    });

    test('knows when the day\'s searches are used up', () async {
      final g = await signedIn();
      api = (_) => reason(403, 'quotaExceeded');
      await expectLater(g.look('x'), says(FailureKind.rateLimited, startsWith('Google allows 100 searches a day')));
      expect((g.canLook, g.signedIn), (false, true));
      now = now.add(const Duration(minutes: 1));
      final h = await signedIn();
      await expectLater(h.videos({vid(1)}), says(FailureKind.rateLimited));
      expect((h.canLook, h.signedIn), (false, true));
    });
  });

  test('reads lengths', () {
    const s = Duration(seconds: 1);
    for (final (text, length) in [
      ('PT1H2M3S', s * 3723),
      ('P1DT2H', const Duration(hours: 26)),
      ('PT0S', Duration.zero),
      ('P0D', Duration.zero),
      ('PT4M', s * 240),
      ('PT45S', s * 45),
      ('P1W', const Duration(days: 7)),
      ('P', null),
      ('PT', null),
      ('', null),
      ('3:45', null),
      ('PT3', null),
      ('PT99999999999999999999S', null),
      (null, null),
      (12, null),
    ]) {
      expect(isoDuration(text), length, reason: '$text');
    }
  });
}
