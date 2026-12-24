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

Map<String, Object?> format(int itag, String mime, {int bitrate = 128000}) => {
      'itag': itag,
      'url': 'https://media.googlevideo.test/$itag?c=ANDROID',
      'mimeType': mime,
      'bitrate': bitrate,
      'contentLength': '1000',
      'quality': 'tiny',
      if (mime.startsWith('video')) ...{'qualityLabel': '360p', 'width': 640, 'height': 360, 'fps': 25},
    };

final video = format(18, 'video/mp4; codecs="avc1.42001E, mp4a.40.2"');
final aac = format(140, 'audio/mp4; codecs="mp4a.40.2"');
final opus = format(251, 'audio/webm; codecs="opus"', bitrate: 160000);

Map<String, Object?> player({String status = 'OK', String? reason, List<Object?> adaptive = const []}) => {
      'playabilityStatus': {'status': status, 'reason': ?reason},
      'videoDetails': {
        'videoId': id,
        'title': 'Песня',
        'author': 'Band - Topic',
        'channelId': 'UCabcdefghijklmnopqrstuv',
        'lengthSeconds': '200',
      },
      'streamingData': {
        'formats': [video],
        'adaptiveFormats': adaptive,
        'hlsManifestUrl': 'https://hls.test/x',
        'dashManifestUrl': 'https://dash.test/x',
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
  FakeHost server(Map<String, Object?> answer, {Map<String, Object?>? watch, int media = 200}) => FakeHost((r) {
        if (r.url.path == '/watch') return page('ytInitialPlayerResponse', watch ?? player());
        if (r.url.path == '/youtubei/v1/player') return json(answer);
        return http.Response('', media, headers: {'content-type': 'audio/mp4'});
      });

  test('search', () async {
    final f = FakeHost((_) => page('ytInitialData', results([result(id), result('live_stream', length: null)])));
    final t = (await YouTubeSource(client: f.client).search('夜')).single;
    expect((t.id, t.title, t.artist, t.duration, t.link),
        ('youtube:$id', '夜', 'Band', const Duration(minutes: 3, seconds: 20), 'https://www.youtube.com/watch?v=$id'));
    final empty = FakeHost((_) => page('ytInitialData', results([])));
    expect(await YouTubeSource(client: empty.client).search('x'), isEmpty);
  });

  test('only audio is chosen, and no video address is ever contacted', () async {
    final f = server(player(adaptive: [format(137, 'video/mp4; codecs="avc1.640028"'), opus, aac]));
    final ref = await YouTubeSource(client: f.client).resolveAudio('youtube:$id');
    expect((ref.url.path, ref.mimeType, ref.contentLength), ('/140', 'audio/mp4', 1000));
    expect(f.requests.map((r) => r.url.path).toSet(), {'/watch', '/youtubei/v1/player', '/251'});
  });

  test('a song with only video streams is refused', () async {
    final f = server(player(adaptive: [format(137, 'video/mp4; codecs="avc1.640028"')]));
    await expectLater(YouTubeSource(client: f.client).resolveAudio('youtube:$id'), failsWith(FailureKind.unavailable));
    expect(f.requests, hasLength(2));
  });

  group('a refusal is final: nothing is sent after it', () {
    final signIn = player(status: 'LOGIN_REQUIRED', reason: 'Sign in to confirm you’re not a bot');
    for (final (name, make, kind, count) in <(String, FakeHost Function(), FailureKind, int)>[
      ('sign-in from the player', () => server(signIn), FailureKind.needsVerification, 2),
      ('sign-in on the page', () => server(player(), watch: signIn), FailureKind.needsVerification, 1),
      ('unplayable', () => server(player(status: 'UNPLAYABLE')), FailureKind.unavailable, 2),
      ('403 on the stream', () => server(player(adaptive: [aac]), media: 403), FailureKind.blocked, 3),
      ('403 on the page', () => FakeHost((_) => http.Response('', 403)), FailureKind.blocked, 1),
      ('429', () => FakeHost((_) => http.Response('', 429)), FailureKind.rateLimited, 1),
    ]) {
      test(name, () async {
        final f = make();
        await expectLater(YouTubeSource(client: f.client).resolveAudio('youtube:$id'), failsWith(kind));
        expect(f.requests, hasLength(count));
      });
    }

    test('403 while searching or reading', () async {
      final f = FakeHost((_) => http.Response('', 403));
      final s = YouTubeSource(client: f.client);
      await expectLater(s.search('x'), failsWith(FailureKind.blocked));
      final ref = AudioStreamRef(
          url: Uri.parse('https://m.test/a'), mimeType: 'audio/mp4', contentLength: 9, bitrate: 1);
      await expectLater(s.readAudio(ref).toList(), failsWith(FailureKind.blocked));
      expect(f.requests, hasLength(2));
    });
  });

  test('reading checks the type again', () async {
    var type = 'audio/mp4';
    final s = YouTubeSource(client: FakeHost((r) => media(r, [1, 2, 3, 4], type: type)).client);
    final ref =
        AudioStreamRef(url: Uri.parse('https://m.test/a'), mimeType: 'audio/mp4', contentLength: 4, bitrate: 1);
    expect(await collect(s.readAudio(ref, start: 1, end: 3)), [2, 3]);
    type = 'video/mp4';
    await expectLater(s.readAudio(ref).toList(), failsWith(FailureKind.unavailable));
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
    await expectLater(s.resolveAudio('youtube:nope'), failsWith(FailureKind.unavailable));
  });

  test('offline and unreadable pages', () async {
    final offline = FakeHost((_) => throw const SocketException('no route'));
    await expectLater(YouTubeSource(client: offline.client).search('x'), failsWith(FailureKind.offline));
    final bad = server({}, watch: player());
    await expectLater(YouTubeSource(client: bad.client).resolveAudio('youtube:$id'), throwsA(isA<AppFailure>()));
  });
}
