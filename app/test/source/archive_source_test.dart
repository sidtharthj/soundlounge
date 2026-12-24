import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/source/archive_source.dart';

import 'fakes.dart';

Map<String, Object?> item(List<Object?> files, [Map<String, Object?> meta = const {}]) => {
      'metadata': {
        'mediatype': 'audio',
        'title': 'The Album',
        'creator': 'The Band',
        'licenseurl': 'http://creativecommons.org/licenses/by-nc-nd/3.0/',
        ...meta,
      },
      'files': files,
    };

Object docs(List<String> ids) => {
      'response': {'docs': [for (final i in ids) {'identifier': i}]},
    };

/// Answers searches with [found] and metadata from [items].
FakeHost server(Map<String, Object?> items, {List<String>? found}) => FakeHost((r) {
      if (r.url.path == '/advancedsearch.php') return json(docs(found ?? items.keys.toList()));
      final body = items[r.url.pathSegments.last];
      return body is int ? http.Response('', body) : json(body ?? {});
    });

void main() {
  test('one track per song: mp3 first, tags borrowed from the original, in album order', () async {
    final f = server({
      'alb': item([
        {'name': '02 b.flac', 'source': 'original', 'format': 'Flac', 'title': 'Второй', 'track': '2/2', 'length': '61.5', 'artist': 'Guest'},
        {'name': '02 b.mp3', 'source': 'derivative', 'format': 'VBR MP3', 'original': '02 b.flac'},
        {'name': '02 b_64kb.mp3', 'source': 'derivative', 'format': '64Kbps MP3', 'original': '02 b.flac'},
        {'name': '02 b.ogg', 'source': 'derivative', 'format': 'Ogg Vorbis', 'original': '02 b.flac'},
        {'name': '01 - First_Song.mp3', 'source': 'original', 'track': '1', 'length': '03:51'},
        {'name': '01 - First_Song.ogg', 'source': 'original'},
        {'name': 'cover.jpg'},
        {'name': 'film.mp4'},
        {'name': 'list.m3u'},
        {'name': 'secret.mp3', 'private': 'true'},
        {'title': 'no name'},
        null,
      ]),
    });
    final t = await ArchiveSource(client: f.client).search('x');
    expect(t.map((t) => (t.id, t.title, t.artist, t.duration)), [
      ('archive:alb/01 - First_Song.mp3', 'First Song', 'The Band', const Duration(minutes: 3, seconds: 51)),
      ('archive:alb/02 b.mp3', 'Второй', 'Guest', const Duration(milliseconds: 61500)),
    ]);
    expect((t[0].album, t[0].license, t[0].link, t[0].artUrl),
        ('The Album', 'CC BY-NC-ND 3.0', 'https://archive.org/details/alb', 'https://archive.org/services/img/alb'));
  });

  test('missing fields', () async {
    final f = server({
      'x': {
        'metadata': {'mediatype': 'audio'},
        'files': [{'name': '07.mp3', 'length': 'abc'}, {'name': 'z.mp3', 'length': '0'}],
      },
    });
    final t = await ArchiveSource(client: f.client).search('x');
    expect(t.map((t) => (t.title, t.artist, t.album, t.duration, t.license)), [
      ('07', 'Unknown artist', 'x', Duration.zero, null),
      ('z', 'Unknown artist', 'x', Duration.zero, null),
    ]);
  });

  test('at most six items are read, the limit is shared, and one broken item is skipped', () async {
    final songs = [for (var i = 0; i < 9; i++) {'name': 's$i.mp3'}];
    final f = server({'i0': 404, for (var i = 1; i < 9; i++) 'i$i': item(songs)});
    final t = await ArchiveSource(client: f.client).search('x', limit: 10);
    expect(t, hasLength(10));
    expect({for (final x in t) x.nativeId.split('/').first}, {'i1', 'i2', 'i3', 'i4', 'i5'});
    expect(f.requests.where((r) => r.url.path.startsWith('/metadata/')), hasLength(6));
  });

  test('search text cannot act as search syntax, and open licences are asked for first', () async {
    final f = server({}, found: []);
    expect(await ArchiveSource(client: f.client).search('Ça va) OR collection:(x "日本'), isEmpty);
    final q = f.requests.map((r) => r.url.queryParameters['q']!).toList();
    expect(q, hasLength(2));
    expect(q[0], startsWith('(title:(ça va or collection x 日本) OR'));
    expect(q[0], contains('licenseurl:*creativecommons*'));
    expect(q[0], contains('mediatype:audio'));
    expect(q[1], isNot(contains('licenseurl')));
    f.requests.clear();
    expect(await ArchiveSource(client: f.client).search('?!'), isEmpty);
    expect(f.requests, isEmpty);
  });

  test('failures', () async {
    for (final (status, kind) in [(403, FailureKind.blocked), (429, FailureKind.rateLimited)]) {
      await expectLater(ArchiveSource(client: FakeHost((_) => http.Response('', status)).client).search('x'), failsWith(kind));
      await expectLater(ArchiveSource(client: server({'a': status}).client).search('x'), failsWith(kind));
    }
    await expectLater(
        ArchiveSource(client: FakeHost((_) => http.Response('<html>', 200)).client).search('x'), failsWith(FailureKind.unknown));
  });

  test('links', () async {
    final f = server({
      'alb': item([{'name': 'cd 1/a.mp3'}, {'name': 'cd 1/b.mp3'}]),
      'film': item([{'name': 'a.mp3'}], {'mediatype': 'movies'}),
      'lent': item([{'name': 'a.mp3'}], {'access-restricted-item': 'true'}),
      'none': item([]),
    });
    final s = ArchiveSource(client: f.client);
    final all = await s.openLink('archive.org/details/alb');
    expect((all.title, all.tracks.length), ('The Album', 2));
    expect((await s.openLink('https://archive.org/download/alb/cd%201/b.mp3')).tracks.single.title, 'b');
    for (final bad in ['x', 'https://archive.org/', 'https://archive.org/details', 'https://archive.org/details/gone',
        'https://archive.org/details/film', 'https://archive.org/details/lent', 'https://web.archive.org/details/alb',
        'https://archive.org/details/%ff%']) {
      await expectLater(s.openLink(bad), failsWith(FailureKind.badLink), reason: bad);
    }
    await expectLater(s.openLink('https://archive.org/details/none'), failsWith(FailureKind.unavailable));
  });

  test('related: same creator first, otherwise the rest of the album', () async {
    const seed = Track(id: 'archive:alb/a.mp3', title: '', artist: '', duration: Duration.zero);
    final items = {
      'alb': item([{'name': 'a.mp3'}, {'name': 'b.mp3'}]),
      'other': item([{'name': 'c.mp3'}]),
    };
    expect((await ArchiveSource(client: server(items).client).related(seed)).map((t) => t.id), ['archive:other/c.mp3']);
    expect((await ArchiveSource(client: server(items, found: ['alb']).client).related(seed)).map((t) => t.id),
        ['archive:alb/b.mp3']);
  });

  test('resolve encodes the file name and refuses anything that is not audio', () async {
    var type = 'audio/mpeg';
    final f = FakeHost((r) => r.url.host == 'archive.org' ? redirect('https://node.test/f') : media(r, [1, 2, 3], type: type));
    final s = ArchiveSource(client: f.client);
    final ref = await s.resolveAudio('archive:alb/cd 1/a #1?.mp3');
    expect('${ref.url}', 'https://archive.org/download/alb/cd%201/a%20%231%3F.mp3');
    expect(await collect(s.readAudio(ref, start: 1)), [2, 3]);
    type = 'video/mp4';
    await expectLater(s.resolveAudio('archive:alb/a.mp3'), failsWith(FailureKind.unavailable));
    await expectLater(s.readAudio(ref).toList(), failsWith(FailureKind.unavailable));
  });
}
