import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:phonl/core/models.dart';
import 'package:phonl/source/youtube_source.dart';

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

class _Host extends http.BaseClient {
  _Host(this.answer);
  final http.StreamedResponse Function(http.BaseRequest r) answer;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async => answer(request);
}

class _Landed extends http.StreamedResponse implements http.BaseResponseWithUrl {
  _Landed(this.url, Stream<List<int>> body, http.BaseRequest request) : super(body, 200, request: request);
  @override
  final Uri url;
}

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

  test('only YouTube is asked and believed, and only so much is read', () async {
    final sent = <Uri>[];
    http.Client answering(Uri from, Stream<List<int>> body) => _Host((r) {
          sent.add(r.url);
          return _Landed(from, body, r);
        });
    final page = Uri.parse('https://www.youtube.com/results');
    for (final from in ['https://evil.test/results', 'http://www.youtube.com/results', 'https://www.youtube.com.evil.test/']) {
      await expectLater(YouTubeSource(client: answering(Uri.parse(from), const Stream.empty())).search('x'),
          failsWith(FailureKind.blocked), reason: from);
    }
    var read = 0;
    final endless = Stream.periodic(Duration.zero, (_) => List.filled(1 << 20, 32)).map((p) {
      read += p.length;
      return p;
    });
    await expectLater(YouTubeSource(client: answering(page, endless)).search('x'), failsWith(FailureKind.unknown));
    expect(read, lessThan(26 << 20));

    sent.clear();
    final guard = YouTubeGuard(answering(page, const Stream.empty()));
    await expectLater(guard.get(Uri.parse('http://192.168.1.1/')), throwsA(isA<Error>()));
    expect(sent, isEmpty);
  });

  test('Google\'s check for robots is a refusal, and is not followed', () async {
    for (final to in [
      'https://www.google.com/sorry/index?continue=https://www.youtube.com/results',
      'https://www.youtube.com/results?search_query=x&google_abuse=GOOGLE_ABUSE_EXEMPTION%3DID',
      'https://consent.youtube.com/m?continue=x',
      'https://accounts.google.com/ServiceLogin',
    ]) {
      final f = FakeHost((_) => redirect(to));
      await expectLater(YouTubeSource(client: f.client).search('x'), failsWith(FailureKind.needsVerification), reason: to);
      expect(f.requests, hasLength(1));
      expect(f.requests.single.followRedirects, isFalse);
    }
    final away = FakeHost((_) => redirect('https://evil.test/'));
    await expectLater(YouTubeSource(client: away.client).search('x'), failsWith(FailureKind.blocked));
    expect(away.requests, hasLength(1));
    // YouTube may still move a page of its own.
    final moved = FakeHost((r) => r.url.path == '/new' ? page('ytInitialData', results([result(id)])) : redirect('/new'));
    expect(await YouTubeSource(client: moved.client).search('x'), hasLength(1));
    final round = FakeHost((_) => redirect('/results'));
    await expectLater(YouTubeSource(client: round.client).search('x'), failsWith(FailureKind.needsVerification));
    expect(round.requests, hasLength(4));
  });

  test('one video by its id', () async {
    final f = FakeHost((_) => json({'title': ' Low tide ', 'author_name': 'Sable Coast - Topic'}));
    final t = await YouTubeSource(client: f.client).video(id);
    expect((t.id, t.title, t.artist, t.duration), ('youtube:$id', 'Low tide', 'Sable Coast', Duration.zero));
    expect('${f.requests.single.url}', 'https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D$id');
    for (final (status, kind) in [
      (400, FailureKind.unavailable),
      (401, FailureKind.unavailable),
      (404, FailureKind.unavailable),
      (429, FailureKind.rateLimited),
      (503, FailureKind.unavailable),
    ]) {
      final no = FakeHost((_) => http.Response('no', status));
      await expectLater(YouTubeSource(client: no.client).video(id), failsWith(kind), reason: '$status');
      expect(no.requests, hasLength(1));
    }
    final odd = FakeHost((_) => http.Response('<html>', 200));
    await expectLater(YouTubeSource(client: odd.client).video(id), failsWith(FailureKind.unknown));
    await expectLater(YouTubeSource(client: f.client).video('../x'), failsWith(FailureKind.unavailable));
    expect(f.requests, hasLength(1));
  });

  test('pages that may be opened', () {
    for (final good in ['https://www.youtube.com/watch?v=$id', 'https://youtu.be/$id', 'https://music.youtube.com/']) {
      expect(isYouTubePage(Uri.parse(good)), isTrue, reason: good);
    }
    for (final bad in ['http://www.youtube.com/', 'https://youtube.com.evil.test/', 'https://evilyoutube.com/', 'javascript:alert(1)',
        'https://www.youtube.com@evil.test/', 'https://me@www.youtube.com/', 'file:///c:/x.exe', 'intent://youtube.com/#Intent;end', 'youtube.com']) {
      expect(isYouTubePage(Uri.parse(bad)), isFalse, reason: bad);
    }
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
