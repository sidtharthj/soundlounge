import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/bring/list_files.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/models.dart';

Uint8List _bytes(String s) => utf8.encode(s);

List<WantedList> _read(String name, String text) => readLists(name, _bytes(text));

Uint8List _zip(Map<String, Object> files, {bool stored = false}) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    final data = value is String ? _bytes(value) : value as Uint8List;
    archive.add(stored ? ArchiveFile.noCompress(key, data.length, data) : ArchiveFile.bytes(key, data));
  }
  return ZipEncoder().encodeBytes(archive);
}

Uint8List _utf16(String s, Endian endian) {
  final data = ByteData(s.length * 2 + 2)..setUint16(0, 0xFEFF, endian);
  for (var i = 0; i < s.length; i++) {
    data.setUint16(i * 2 + 2, s.codeUnitAt(i), endian);
  }
  return data.buffer.asUint8List();
}

/// 'artist|title|seconds|video' of each song, or the video alone, for short comparisons.
List<String> _songs(WantedList list) => [
      for (final s in list.songs)
        s.title.isEmpty ? s.videoId! : '${s.artist}|${s.title}|${s.duration.inSeconds}|${s.videoId ?? ''}',
    ];

Matcher _fails(FailureKind kind, String message) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', kind)
    .having((f) => f.message, 'message', message));

final _nothing = _fails(FailureKind.badLink, 'There are no playlists in that file.');

const _takeout = 'Video ID,Playlist Video Creation Timestamp\n'
    'dQw4w9WgXcQ,2026-07-06T07:37:02+00:00\n'
    '9bZkp7q19f0,2026-07-06T07:38:02+00:00\n';

const _spotify = '{"playlists":[{"name":"Road trip","lastModifiedDate":"2024-01-01","items":['
    '{"track":{"trackName":"Heroes","artistName":"David Bowie","albumName":"x","trackUri":"spotify:track:1"},'
    '"episode":null,"localTrack":null,"addedDate":"2024-01-01"},'
    '{"track":null,"episode":{"episodeName":"Talk"},"localTrack":null},'
    '{"track":{"trackName":5,"artistName":"x"}}, 7]},'
    '{"name":"Empty","items":[]},{"name":"Odd","items":"none"},null]}';

const _library = '{"tracks":[{"artist":"ABBA","album":"x","track":"SOS","uri":"spotify:track:2"},{"artist":"x"}],'
    '"albums":[]}';

void main() {
  group('Google Takeout', () {
    test('a playlist, whatever the language of its columns and name', () {
      for (final (name, header, title) in [
        ('Road trip-videos.csv', 'Video ID,Playlist Video Creation Timestamp', 'Road trip'),
        ('Takeout/YouTube/playlists/Road trip-Videos.csv', 'Video-ID,Zeitstempel der Erstellung', 'Road trip'),
        (r'C:\x\Road trip videos.csv', 'ID de la vidéo,Code temporel', 'Road trip'),
        ('Trajet-vidéos.csv', '動画 ID,再生リストの動画の作成タイムスタンプ', 'Trajet'),
        ('Vol. 2.csv', 'Идентификатор видео,Время', 'Vol. 2'),
        ('Videos.csv', 'x,y', 'Videos'),
      ]) {
        final list = _read(name, _takeout.replaceFirst(RegExp('.*'), header)).single;
        expect(list.title, title, reason: name);
        expect(_songs(list), ['dQw4w9WgXcQ', '9bZkp7q19f0'], reason: name);
      }
    });

    test('an older file begins with the facts of the playlist', () {
      final list = _read(
        'Road trip.csv',
        'Playlist Id,Channel Id,Time Created,Time Updated,Title,Description,Visibility\r\n'
            'PLabcdefghijklmnopqrstuvwxyz012345,UCabcdefghijklmnopqrstuv,2021-03-04 10:11:12 UTC,'
            '2021-03-04 10:11:12 UTC,Road trip,"Long, and\r\nin two lines",Private\r\n\r\n'
            'Video Id,Time Added\r\ndQw4w9WgXcQ, 2021-03-04 10:11:12 UTC\r\n',
      ).single;
      expect(list.title, 'Road trip');
      expect(_songs(list), ['dQw4w9WgXcQ']);
    });

    test('tables without videos yield nothing', () {
      for (final text in [
        'Playlist ID,Add new videos to top,Playlist title (original),Playlist Create Timestamp\n'
            'PLabcdefghijklmnopqrstuvwxyz012345,False,Road trip,2026-07-06T07:37:02+00:00\n',
        'Playlist Id,Channel Id,Time Created,Time Updated,Title,Description,Visibility\n'
            'PLabcdefghijklmnopqrstuvwxyz012345,UCabcdefghijklmnopqrstuv,2021-03-04 10:11:12 UTC,x,Road trip,,Private\n',
        'Obst,Menge\nWatermelons,3\nBlueberries,12\n',
        'Obst,Tag\nWatermelons,2021-03-04 10:11:12 UTC\nblueberries,2021-03-04 10:11:12 UTC\n',
        'Name,Phone\nJohn,123\n',
      ]) {
        expect(() => _read('playlists.csv', text), _nothing, reason: text);
      }
    });
  });

  group('tables with named columns', () {
    test('Exportify, with several artists, quotes and line breaks', () {
      final list = _read(
        'my_road_trip.csv',
        '"Track URI","Track Name","Album Name","Artist Name(s)","Release Date","Duration (ms)"\r\n'
            '"spotify:track:1","Under Pressure","x","Queen;David Bowie","1981","248440"\r\n'
            '"spotify:track:2","The ""Best""\r\nof, all","x","Tina Turner","1989","oops"\r\n'
            '"spotify:track:3","","x","Nobody","1989","1"\r\n\r\n',
      ).single;
      expect((list.title, list.leftOut), ('my road trip', 1));
      expect(_songs(list), ['Queen, David Bowie|Under Pressure|248|', 'Tina Turner|The "Best" of, all|0|']);
    });

    test('a playlist column makes one list each, in order', () {
      final lists = _read(
        'My Spotify Library.csv',
        'Track name,Artist name,Album,Playlist name,Type,ISRC\n'
            'SOS,ABBA,x,Zebra,Playlist,1\nHeroes,David Bowie,x,Apple,Playlist,2\n'
            'Waterloo,ABBA,x,Zebra,Playlist,3\nHelp!,The Beatles,x,,Favorite,4\n',
      );
      expect([for (final l in lists) l.title], ['Zebra', 'Apple', 'My Spotify Library']);
      expect(_songs(lists.first), ['ABBA|SOS|0|', 'ABBA|Waterloo|0|']);
    });

    test('semicolons, tabs, and every way to store the letters', () {
      const text = 'title;artist;album\nDöner, bitte;Die Ärzte;x\n';
      for (final (name, bytes) in [
        ('a.csv', _bytes(text)),
        ('a.csv', _bytes('\uFEFF$text')),
        ('a.csv', _utf16(text, Endian.little)),
        ('a.csv', _utf16(text, Endian.big)),
        ('a.csv', latin1.encode(text)),
        ('a.csv', _bytes(text.replaceAll(';', '\t'))),
        ('a.txt', _bytes(text)),
        ('a', _bytes(text.replaceAll('\n', '\r'))),
      ]) {
        expect(_songs(readLists(name, bytes).single), ['Die Ärzte|Döner, bitte|0|'], reason: name);
      }
    });

    test('old Windows quotes survive', () {
      final bytes = Uint8List.fromList([...ascii.encode('title,artist\nDon'), 0x92, ...ascii.encode('t Stop,Fleetwood Mac')]);
      expect(readLists('a.csv', bytes).single.songs.single.title, 'Don\u2019t Stop');
    });

    test('one broken letter does not spoil the others', () {
      final bytes = _bytes('title,artist\nДом,Кино\nx,y')..[_bytes('title,artist\nД').length - 1] = 0x20;
      expect(readLists('a.csv', bytes).single.songs.first.artist, 'Кино');
    });

    test('titles alone are enough, and an open quote does no harm', () {
      expect(_songs(_read('a.csv', 'Title\nSOS\n').single), ['|SOS|0|']);
      expect(_songs(_read('a.csv', 'Title,Artist\nSOS,ABBA\n"Help,The Beatles').single), ['ABBA|SOS|0|', '|Help,The Beatles|0|']);
    });
  });

  group('Spotify', () {
    test('playlists', () {
      final list = _read('Playlist1.json', _spotify).single;
      expect((list.title, list.leftOut), ('Road trip', 3));
      expect(_songs(list), ['David Bowie|Heroes|0|']);
    });

    test('liked songs', () {
      final list = _read('YourLibrary.json', _library).single;
      expect((list.title, list.leftOut), ('Liked on Spotify', 1));
      expect(_songs(list), ['ABBA|SOS|0|']);
    });

    test('other JSON yields nothing', () {
      for (final text in ['{}', '[]', '7', '{"playlists":{}}', '{"tracks":[1,null]}', '{"playlists":[', '[{"a":1}]', '']) {
        expect(() => _read('x.json', text), _nothing, reason: text);
      }
      expect(() => _read('x', '{"playlists":['), _nothing);
    });
  });

  test('M3U', () {
    final list = _read(
      'Road_trip.m3u8',
      '#EXTM3U\r\n#EXTINF:215,Queen - Under Pressure\r\nC:\\Music\\1.mp3\r\n'
          '#EXTINF:-1,Waterloo\r\nhttps://www.youtube.com/watch?v=dQw4w9WgXcQ\r\n'
          'https://youtu.be/9bZkp7q19f0\r\nC:\\Music\\2.mp3\r\n#EXTINF:99999999999999999999,ABBA - SOS\r\n',
    ).single;
    expect((list.title, list.leftOut), ('Road trip', 1));
    expect(_songs(list), ['Queen|Under Pressure|215|', '|Waterloo|0|dQw4w9WgXcQ', '9bZkp7q19f0', 'ABBA|SOS|0|']);
    expect(_read('noname', '#EXTM3U\n#EXTINF:1,A - B\nx').single.songs.single.artist, 'A');
    expect(() => _read('stream.m3u8', '#EXTM3U\n#EXTINF:10,\n1.ts\n#EXTINF:10,\n2.ts'), _nothing);
  });

  group('lines', () {
    test('songs and links', () {
      final list = readSongLines(
        '1. Queen - Under Pressure\n12) ABBA \u2013 SOS\n\n  Jay-Z - 99 Problems - Live \n7.5 Weeks\nWaterloo\n'
        '1)2Pac - Changes\n99 Luftballons\n'
        'https://www.youtube.com/watch?list=x&v=dQw4w9WgXcQ\nyoutu.be/9bZkp7q19f0?t=3\n'
        'https://youtube.com/shorts/abcdefghijk\n3. https://music.youtube.com/watch?v=a-c_efghijk\n'
        'https://www.youtube.com/playlist?list=PLx\nhttps://open.spotify.com/track/1\n'
        'https://evil.com/watch?v=dQw4w9WgXcQ\nyoutube.com/watch?v=%zz\n',
      )!;
      expect(list.leftOut, 4);
      expect(_songs(list), [
        'Queen|Under Pressure|0|',
        'ABBA|SOS|0|',
        'Jay-Z|99 Problems - Live|0|',
        '|7.5 Weeks|0|',
        '|Waterloo|0|',
        '2Pac|Changes|0|',
        '|99 Luftballons|0|',
        'dQw4w9WgXcQ',
        '9bZkp7q19f0',
        'abcdefghijk',
        'a-c_efghijk',
      ]);
    });

    test('a text file, also one that starts with a bracket', () {
      final list = _read('Road_trip.txt', '[Intro] - Hello\nABBA - SOS').single;
      expect(list.title, 'Road trip');
      expect(_songs(list), ['[Intro]|Hello|0|', 'ABBA|SOS|0|']);
      expect(readSongLines('ABBA - SOS', title: 'Mine')!.title, 'Mine');
    });

    test('what is no list of songs yields nothing', () {
      for (final text in ['', ' \n ', '<!DOCTYPE html><p>x', '<html>', 'x\u0000y', 'a\n' * 20001, 'https://a.com']) {
        expect(readSongLines(text), isNull);
        expect(() => _read('a.txt', text), _nothing);
      }
      expect(readSongLines([for (var i = 0; i < 20000; i++) 'a'].join('\n'))!.songs.length, 1);
    });
  });

  test('texts are cleaned and cut, and exact repeats dropped', () {
    final list = readSongLines('A\u202E - B\u0007C\nA - B C\nA - b c\n${'x' * 5000}\n${'\u{1F3B5}' * 300}')!;
    expect(_songs(list).take(2), ['A|B C|0|', 'A|b c|0|']);
    expect(list.songs[2].title, 'x' * 200);
    expect(list.songs[3].title, '\u{1F3B5}' * 200);
    expect(list.leftOut, 0);
  });

  test('limits of songs, lists and size', () {
    final long = readSongLines([for (var i = 0; i < 5010; i++) 'A - $i'].join('\n'))!;
    expect((long.songs.length, long.leftOut), (5000, 10));

    final many = _read('a.csv', 'title,artist,playlist\n${[for (var i = 0; i < 510; i++) 'x,y,P$i\n'].join()}');
    expect((many.length, many.last.title), (500, 'P499'));

    final tooLarge = _fails(FailureKind.storage, 'That file is too large.');
    expect(() => readLists('a.zip', Uint8List(200 * 1024 * 1024 + 1)), tooLarge);
    expect(() => readLists('a.txt', Uint8List(20 * 1024 * 1024 + 1)), tooLarge);
  });

  group('zip', () {
    test('the playlists of a whole export, in order and nothing else', () {
      final lists = readLists(
        'export.zip',
        _zip({
          'Takeout/archive_browser.html': '<html>',
          'Takeout/YouTube and YouTube Music/playlists/playlists.csv':
              'Playlist ID,Playlist title (original)\nPLabcdefghijklmnopqrstuvwxyz012345,Road trip\n',
          'Takeout/YouTube and YouTube Music/playlists/Road trip-videos.csv': _takeout,
          'Takeout/Saved/Favourites.csv': 'Title,Note,URL,Comment\nA good place,,https://a.com,\n',
          'Takeout/readme.txt': 'Hello.\nThese are your files.\nThey are yours.\n',
          'Spotify Account Data/Playlist1.json': _spotify,
          'Spotify Account Data/YourLibrary.json': _library,
          'Spotify Account Data/Userdata.json': '{"username":"x"}',
          'Spotify Account Data/broken.json': '{"playlists":',
          'inner.zip': _zip({'Inner-videos.csv': _takeout}),
          'songs.txt': 'ABBA - SOS\nWaterloo\n',
          'list.m3u': '#EXTINF:1,A - B\nx\n',
        }),
      );
      expect([for (final l in lists) l.title], ['Road trip', 'Road trip', 'Liked on Spotify', 'songs', 'list']);
    });

    test('one damaged entry does not cost the others', () {
      final zip = _zip({'One.csv': _takeout, 'Two.csv': _takeout, 'Three.csv': _takeout}, stored: true);
      final hit = latin1.decode(zip).indexOf('dQw4w9WgXcQ', latin1.decode(zip).indexOf('Two.csv'));
      zip[hit] ^= 1;
      expect([for (final l in readLists('a.zip', zip)) l.title], ['One', 'Three']);
    });

    test('damaged everywhere: a list or an AppFailure, never anything else', () {
      final whole = _zip({'One.csv': _takeout, 'Two.json': _spotify, 'Three.txt': 'A - B'});
      final random = Random(1);
      void attempt(Uint8List bytes) {
        try {
          expect(readLists('a.zip', bytes), isNotEmpty);
        } on AppFailure catch (f) {
          expect(f.kind, FailureKind.badLink);
        }
      }

      for (var i = 0; i < whole.length; i++) {
        attempt(Uint8List.sublistView(whole, 0, i));
        attempt(Uint8List.fromList(whole)..[i] ^= 0xFF);
        attempt(Uint8List.fromList(whole)..[i] = random.nextInt(256));
      }
    });

    test('entries that would fill the memory are left alone', () {
      final big = Uint8List(20 * 1024 * 1024 + 1)..fillRange(0, 20 * 1024 * 1024 + 1, 0x20);
      expect([for (final l in readLists('a.zip', _zip({'Big.txt': big, 'One.csv': _takeout}))) l.title], ['One']);

      // It says it is small, and is not.
      final lying = _zip({'Lie.txt': 'A - B\n' * 100000, 'One.csv': _takeout});
      final data = ByteData.sublistView(lying);
      for (var i = 0; i < lying.length - 30; i++) {
        final at = switch (data.getUint32(i, Endian.little)) { 0x04034b50 => 22, 0x02014b50 => 24, _ => 0 };
        if (at > 0 && data.getUint32(i + at, Endian.little) == 600000) data.setUint32(i + at, 10, Endian.little);
      }
      expect([for (final l in readLists('a.zip', lying)) l.title], ['One']);
    });

    test('no more than 100 MB and 2000 entries', () {
      final block = Uint8List(18 * 1024 * 1024);
      List<String> titles(Map<String, Object> files) => [for (final l in readLists('a.zip', _zip(files))) l.title];
      expect(titles({'One.csv': _takeout, for (var i = 0; i < 6; i++) '$i.txt': block, 'Two.csv': _takeout}), ['One']);
      expect(titles({'One.csv': _takeout, for (var i = 0; i < 1999; i++) '$i.txt': 'x', 'Two.csv': _takeout}), ['One']);
      // Other files do not count, since an export can be full of photos.
      expect(titles({for (var i = 0; i < 2100; i++) '$i.jpg': 'x', 'Two.csv': _takeout}), ['Two']);
    });
  });

  test('random bytes and random text end in a list or an AppFailure', () {
    final random = Random(7);
    const pieces = ['"', ',', ';', '\t', '\n', '\r', 'title', 'artist', '#EXTINF:', '1', ' - ', '{', '[', 'youtu.be/', '%', '\u{1F3B5}'];
    for (var i = 0; i < 3000; i++) {
      final name = 'a${const ['', '.csv', '.json', '.txt', '.m3u', '.zip'][i % 6]}';
      final noise = Uint8List.fromList([for (var n = random.nextInt(300); n > 0; n--) random.nextInt(256)]);
      final text = [for (var n = random.nextInt(60); n > 0; n--) pieces[random.nextInt(pieces.length)]].join();
      final head = const [<int>[], [0x50, 0x4B, 3, 4], [0xFF, 0xFE], [0xFE, 0xFF], [0xEF, 0xBB, 0xBF]][i % 5];
      for (final bytes in [Uint8List.fromList([...head, ...noise]), _bytes(text)]) {
        try {
          expect(readLists(name, bytes), isNotEmpty);
        } on AppFailure catch (f) {
          expect(f.message, endsWith('.'));
        }
      }
      readSongLines(text);
    }
  });

  test('millions of lists within lists are refused before they fill the memory', () {
    final deep = Uint8List(20 * 1024 * 1024)..fillRange(0, 20 * 1024 * 1024, 0x5b);
    final watch = Stopwatch()..start();
    expect(() => readLists('x.json', deep), throwsA(isA<AppFailure>()));
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    const quoted = r'{"playlists":[{"name":"[[[\"[[[","items":[{"track":{"trackName":"A","artistName":"B"}}]}]}';
    expect(readLists('Playlist1.json', utf8.encode(quoted)).single.songs, hasLength(1));
  });
}
