// Looks for a few well-known songs on the real YouTube, as bringing in a playlist does, and prints what it would take.
//   flutter test tool/match_check.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/bring/finder.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/source/youtube_source.dart';

WantedSong _s(String title, String artist, int seconds) =>
    WantedSong(title: title, artist: artist, duration: Duration(seconds: seconds));

void main() {
  test('find them', timeout: const Timeout(Duration(minutes: 3)), () async {
    HttpOverrides.global = null;
    final f = SongFinder(
      WantedList(title: '', songs: [
        _s('夜に駆ける', 'YOASOBI', 261),
        _s('Señorita', 'Shawn Mendes, Camila Cabello', 191),
        _s('Creep - Acoustic', 'Radiohead', 259),
        _s('Do I Wanna Know?', 'Arctic Monkeys', 272),
        _s('No Role Modelz', 'J. Cole', 293),
        const WantedSong(title: 'Numb', artist: 'Linkin Park'),
        const WantedSong(title: 'qzxv nothing like this wvkj', artist: 'Nobody At All 9941'),
        const WantedSong(videoId: 'dQw4w9WgXcQ'),
        const WantedSong(videoId: 'aaaaaaaaaaa'),
      ]),
      YouTubeSource(),
    );
    final watch = Stopwatch()..start();
    f.start();
    while (f.working) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    for (var i = 0; i < f.total; i++) {
      final m = f.matchOf(i), t = m?.track;
      // ignore: avoid_print
      print('CHECK ${f.stateOf(i).name.padRight(8)} ${f.list.songs[i].words}  =>  ${t == null ? '-' : '${t.title} | ${t.artist} | ${t.duration.inSeconds}s'}');
    }
    // ignore: avoid_print
    print('CHECK ${f.done} of ${f.total} in ${watch.elapsed.inSeconds} s, trouble: ${f.trouble}');
  });
}
