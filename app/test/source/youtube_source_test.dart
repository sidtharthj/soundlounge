import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/source/youtube_source.dart';

import 'fakes.dart';

const id = 'abcdefghijk';

http.Response page(String variable, Object data) => http.Response.bytes(
    utf8.encode('<html><head><meta property="og:url" content="x"></head><body><div id="player"></div>'
        '<script>ytcfg.set({"INNERTUBE_CONTEXT":{"client":{"visitorData":"v"}}});</script>'
        '${variable == 'ytInitialData' ? '' : '<script>var ytInitialData = {};</script>'}'
        '<script>var $variable = ${jsonEncode(data)};</script></body></html>'),
    200,
    headers: {'content-type': 'text/html; charset=utf-8', 'set-cookie': 'A=b; path=/'});

Map<String, Object?> player({String status = 'OK', String? reason}) => {
      'playabilityStatus': {'status': status, 'reason': ?reason},
      'videoDetails': {
        'videoId': id,
        'title': 'Песня',
        'author': 'Band - Topic',
        'channelId': 'UCabcdefghijklmnopqrstuv',
        'lengthSeconds': '200',
      },
    };

Map<String, Object?> result(String id, {String? length = '3:20'}) => {
      'videoRenderer': {
        'videoId': id,
        'title': {'runs': [{'text': '夜'}]},
        'ownerText': {
          'runs': [
            {'text': 'Band', 'navigationEndpoint': {'browseEndpoint': {'browseId': 'UCabcdefghijklmnopqrstuv'}}},
          ],
        },
        'lengthText': {'simpleText': length ?? ''},
      },
    };

Map<String, Object?> results(List<Object?> items) => {
      'contents': {
        'twoColumnSearchResultsRenderer': {
          'primaryContents': {
            'sectionListRenderer': {
              'contents': [{'itemSectionRenderer': {'contents': items}}],
            },
          },
        },
      },
    };

void main() {
  FakeHost server(Map<String, Object?> watch) =>
      FakeHost((r) => r.url.path == '/watch' ? page('ytInitialPlayerResponse', watch) : http.Response('', 404));

  test('search', () async {
    final f = FakeHost((_) => page('ytInitialData', results([result(id), result('live_stream', length: null)])));
    final t = (await YouTubeSource(client: f.client).search('夜')).single;
    expect((t.id, t.title, t.artist, t.duration, t.link),
        ('youtube:$id', '夜', 'Band', const Duration(minutes: 3, seconds: 20), 'https://www.youtube.com/watch?v=$id'));
    final empty = FakeHost((_) => page('ytInitialData', results([])));
    expect(await YouTubeSource(client: empty.client).search('x'), isEmpty);
  });

  test('songs are left to YouTube\'s own player: nothing is fetched', () async {
    final f = server(player());
    final s = YouTubeSource(client: f.client);
    expect(s.canDownload, isFalse);
    await expectLater(s.resolveAudio('youtube:$id'), failsWith(FailureKind.unavailable));
    final ref = AudioStreamRef(url: Uri.parse('https://m.test/a'), mimeType: 'audio/mp4', contentLength: 9, bitrate: 1);
    await expectLater(s.readAudio(ref).toList(), failsWith(FailureKind.unavailable));
    expect(f.requests, isEmpty);
  });

  group('a refusal is final: nothing is sent after it', () {
    final signIn = player(status: 'LOGIN_REQUIRED', reason: 'Sign in to confirm you’re not a bot');
    for (final (name, make, kind) in <(String, FakeHost Function(), FailureKind)>[
      ('sign-in', () => server(signIn), FailureKind.needsVerification),
      ('403', () => FakeHost((_) => http.Response('', 403)), FailureKind.blocked),
      ('429', () => FakeHost((_) => http.Response('', 429)), FailureKind.rateLimited),
    ]) {
      test(name, () async {
        final f = make();
        await expectLater(YouTubeSource(client: f.client).openLink('https://youtu.be/$id'), failsWith(kind));
        expect(f.requests, hasLength(1));
      });
    }

    test('403 while searching', () async {
      final f = FakeHost((_) => http.Response('', 403));
      await expectLater(YouTubeSource(client: f.client).search('x'), failsWith(FailureKind.blocked));
      expect(f.requests, hasLength(1));
    });
  });

  test('links', () async {
    final s = YouTubeSource(client: server(player()).client);
    for (final link in ['https://youtu.be/$id?t=3', 'music.youtube.com/watch?v=$id&list=RD1', 'https://www.youtube.com/shorts/$id']) {
      final found = await s.openLink(link);
      expect((found.title, found.tracks.single.artist, found.tracks.single.duration.inSeconds), ('Песня', 'Band', 200));
    }
    for (final bad in ['x', 'https://youtube.com', 'https://youtube.com/watch?v=short', 'https://youtube.com/@band',
        'https://youtube.com/playlist', 'https://evil.com/watch?v=$id', 'https://youtube.com/watch?v=%ff']) {
      await expectLater(s.openLink(bad), failsWith(FailureKind.badLink), reason: bad);
    }
    await expectLater(s.related(const Track(id: 'youtube:nope', title: '', artist: '', duration: Duration.zero)), failsWith(FailureKind.unavailable));
  });

  test('offline and unreadable pages', () async {
    final offline = FakeHost((_) => throw const SocketException('no route'));
    await expectLater(YouTubeSource(client: offline.client).search('x'), failsWith(FailureKind.offline));
    final bad = FakeHost((_) => http.Response('<html></html>', 200));
    await expectLater(YouTubeSource(client: bad.client).openLink('https://youtu.be/$id'), throwsA(isA<AppFailure>()));
  });
}
