import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/source/audius_source.dart';
import 'package:soundlounge/source/source_base.dart' as base;

import 'fakes.dart';

Map<String, Object?> song(String id, [Map<String, Object?> more = const {}]) => {
      'id': id,
      'title': 'Song $id',
      'duration': 180,
      'genre': 'Electronic',
      'license': 'All rights reserved',
      'permalink': '/artist/song-$id',
      'is_streamable': true,
      'is_stream_gated': false,
      'is_downloadable': false,
      'is_download_gated': false,
      'artwork': {'150x150': 'https://img.test/150.jpg', '480x480': 'https://img.test/480.jpg'},
      'user_id': 'U1',
      'user': {'id': 'U1', 'name': 'Artist', 'handle': 'artist'},
      ...more,
    };

void main() {
  test('search maps every field and sends the app name', () async {
    final f = FakeHost((_) => json({
          'data': [
            song('a', {'title': '夜のドライブ', 'user': {'name': 'Исполнитель'}, 'album_backlink': {'playlist_name': 'LP'}}),
          ],
        }));
    final t = (await AudiusSource(client: f.client).search(' 夜 & day ', limit: 5)).single;
    expect(f.requests.single.url.path, '/v1/tracks/search');
    expect(f.requests.single.url.queryParameters, {'query': '夜 & day', 'limit': '5', 'app_name': 'SoundLoungePocket'});
    expect(t.toJson(), {
      'id': 'audius:a',
      'title': '夜のドライブ',
      'artist': 'Исполнитель',
      'ms': 180000,
      'album': 'LP',
      'art': 'https://img.test/480.jpg',
      'link': 'https://audius.co/artist/song-a',
      'license': 'All rights reserved',
    });
  });

  test('gated, hidden and broken entries are skipped; sparse ones survive', () async {
    final f = FakeHost((_) => json({
          'data': [
            song('1', {'is_stream_gated': true}),
            song('2', {'is_streamable': false}),
            song('3', {'is_delete': true}),
            song('4', {'is_available': false}),
            song('5', {'access': {'stream': false}}),
            song('6', {'title': null}),
            'nonsense',
            null,
            {'id': 'ok', 'title': 'Bare', 'artwork': null, 'user': null, 'duration': 0},
          ],
        }));
    final t = (await AudiusSource(client: f.client).search('x')).single;
    expect((t.id, t.artist, t.duration, t.artUrl, t.link, t.license),
        ('audius:ok', 'Unknown artist', Duration.zero, null, null, null));
  });

  test('empty results and empty queries', () async {
    for (final body in [{'data': []}, {'data': null}, <String, Object?>{}]) {
      expect(await AudiusSource(client: FakeHost((_) => json(body)).client).search('x'), isEmpty);
    }
    final f = FakeHost((_) => json({}));
    expect(await AudiusSource(client: f.client).search('  '), isEmpty);
    expect(f.requests, isEmpty);
  });

  group('links', () {
    FakeHost server() => FakeHost((r) => switch (r.url.path) {
          '/v1/resolve' => switch (r.url.queryParameters['url']) {
              'https://audius.co/artist/song-a' => redirect('/v1/tracks/a'),
              'https://audius.co/artist/album/lp-1' || 'https://audius.co/artist/playlist/lp-1' =>
                redirect('/v1/playlists/by_permalink/artist/lp-1'),
              _ => json({'code': 404}, 404),
            },
          '/v1/tracks/a' => json({'data': song('a')}),
          '/v1/playlists/by_permalink/artist/lp-1' => json({'data': [{'id': 'P', 'playlist_name': 'My LP'}]}),
          '/v1/playlists/P/tracks' => json({'data': [song('a'), song('b'), song('c', {'is_stream_gated': true})]}),
          _ => http.Response('', 500),
        });

    test('names in any script are encoded once', () async {
      String? asked;
      final host = FakeHost((r) {
        asked ??= r.url.queryParameters['url'];
        return json({'code': 404}, 404);
      });
      final s = AudiusSource(client: host.client);
      await expectLater(s.openLink('https://audius.co/artist/caf%C3%A9'), failsWith(FailureKind.badLink));
      expect(asked, 'https://audius.co/artist/caf%C3%A9');
    });

    test('track, album and playlist', () async {
      final s = AudiusSource(client: server().client);
      expect((await s.openLink('audius.co/artist/song-a?utm=1')).title, 'Song a');
      for (final kind in ['album', 'playlist']) {
        final list = await s.openLink('https://www.audius.co/artist/$kind/lp-1');
        expect((list.title, list.tracks.map((t) => t.nativeId).join()), ('My LP', 'ab'));
      }
    });

    test('bad ones', () async {
      final s = AudiusSource(client: server().client);
      for (final link in ['', 'x', 'https://audius.co', 'https://audius.co/artist', 'https://evil.co/a/b',
          'https://audius.co/a/b/c/d', 'https://audius.co/nobody/nothing', 'https://audius.co.evil.co/a/b']) {
        await expectLater(s.openLink(link), failsWith(FailureKind.badLink), reason: link);
      }
    });
  });

  test('related falls back to the artist, then to the genre, and never returns the seed', () async {
    Future<(List<String>, List<String>)> run(Map<String, List<String>> lists) async {
      final f = FakeHost((r) {
        if (r.url.path == '/v1/tracks/a') return json({'data': song('a')});
        final ids = lists[r.url.path.substring(4)];
        return ids == null ? json({}, 404) : json({'data': [for (final i in ids) song(i)]});
      });
      final found = await AudiusSource(client: f.client).related(
          const Track(id: 'audius:a', title: '', artist: '', duration: Duration.zero));
      return (found.map((t) => t.nativeId).toList(), f.requests.map((r) => r.url.path).toList());
    }

    final (found, asked) = await run({'tracks/a/related': ['a', 'b']});
    expect(found, ['b']);
    expect(asked, ['/v1/tracks/a/related']);
    expect((await run({'users/U1/tracks': ['a', 'c']})).$1, ['c']);
    expect((await run({'users/U1/tracks': ['a'], 'tracks/trending': ['d']})).$1, ['d']);
  });

  test('resolve and read go through the redirect', () async {
    final f = FakeHost((r) => r.url.host == 'api.audius.co'
        ? redirect('https://node.test/cid')
        : media(r, List.filled(5000, 7)));
    final s = AudiusSource(client: f.client);
    final ref = await s.resolveAudio('audius:a');
    expect((ref.url.path, ref.mimeType, ref.contentLength), ('/v1/tracks/a/stream', 'audio/mpeg', 5000));
    expect(await collect(s.readAudio(ref, start: 100, end: 300)), hasLength(200));
    await expectLater(s.resolveAudio('youtube:a'), failsWith(FailureKind.unavailable));
  });

  test('a redirect to video fails', () async {
    final f = FakeHost((r) => r.url.host == 'api.audius.co'
        ? redirect('https://node.test/cid')
        : media(r, [1, 2], type: 'video/mp4'));
    await expectLater(AudiusSource(client: f.client).resolveAudio('audius:a'), failsWith(FailureKind.unavailable));
  });

  test('saving a copy needs the artist\'s permission for that song', () async {
    for (final (fields, allowed) in [
      ({'is_downloadable': true}, true),
      ({'is_downloadable': false}, false),
      ({'is_downloadable': null}, false),
      ({'is_downloadable': true, 'is_download_gated': true}, false),
      ({'is_downloadable': true, 'is_stream_gated': true}, false),
      ({'is_downloadable': true, 'access': {'stream': true, 'download': false}}, false),
    ]) {
      final s = AudiusSource(client: FakeHost((_) => json({'data': song('a', fields)})).client);
      const track = Track(id: 'audius:a', title: '', artist: '', duration: Duration.zero);
      expect(s.whyNotDownload(track), isNotNull, reason: 'unknown songs are refused');
      expect(await base.canDownloadTrack(s, 'audius:a'), allowed, reason: '$fields');
      expect(s.whyNotDownload(track) == null, allowed);
    }
  });
}
