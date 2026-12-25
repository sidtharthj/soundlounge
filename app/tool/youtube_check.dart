// Plays well-known songs in the real app, silently, to see what YouTube's own player allows:
//   flutter build windows --debug -t tool/youtube_check.dart
//   soundlounge.exe <empty folder> [seconds per song] [now|home|signin]
// Uses a library of its own in that folder, never the user's. Writes log.txt there.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:soundlounge/core/contracts.dart';
import 'package:soundlounge/desktop/desktop_window.dart';
import 'package:soundlounge/main.dart' as real;
import 'package:soundlounge/screens/app.dart';
import 'package:soundlounge/screens/account.dart';

const hits = [
  'Rick Astley Never Gonna Give You Up', 'Queen Bohemian Rhapsody', 'The Weeknd Blinding Lights',
  'Ed Sheeran Shape of You', 'Adele Hello', 'Billie Eilish bad guy', 'Taylor Swift Anti-Hero',
  'Dua Lipa Levitating', 'Michael Jackson Billie Jean', 'Nirvana Smells Like Teen Spirit',
  'Eminem Lose Yourself', 'Kendrick Lamar HUMBLE', 'Coldplay Viva La Vida', 'Arctic Monkeys Do I Wanna Know',
  'Daft Punk Get Lucky', 'Beyonce Halo', 'BTS Dynamite', 'Arijit Singh Tum Hi Ho',
  'The Beatles Here Comes the Sun', 'Harry Styles As It Was',
];

class _Folders extends PathProviderPlatform {
  _Folders(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getApplicationCachePath() async => dir;
  @override
  Future<String?> getTemporaryPath() async => dir;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = args[0], each = int.parse(args.elementAtOrNull(1) ?? '8'), mode = args.elementAtOrNull(2) ?? 'now';
  PathProviderPlatform.instance = _Folders(dir);
  final out = File('$dir/log.txt').openWrite(mode: FileMode.append);
  void log(String s) => out.writeln('${DateTime.now().toIso8601String().substring(11, 19)} $s');
  FlutterError.onError = (e) => log('ERROR ${e.exceptionAsString()}');
  debugPrint = (s, {wrapWidth}) => log('app: $s');
  openDesktopWindow();
  runApp(real.Root(start: () async {
    final app = await real.compose();
    await app.player.setVolume(0);
    unawaited(_run(app, log, each, mode));
    return app;
  }));
}

Future<void> _run(App app, void Function(String) log, int each, String mode) async {
  await Future<void>.delayed(const Duration(seconds: 4));
  if (mode == 'signin') {
    unawaited(app.nav.push<void>('YouTube account', (_) => const AccountScreen()));
    await Future<void>.delayed(const Duration(seconds: 1));
    app.input.select();
    log('sign-in page asked for');
    app.nav.notice.addListener(() => log('said: ${app.nav.notice.value}'));
    await Future<void>.delayed(const Duration(seconds: 8));
    // "I have signed in", which nobody did.
    app.input.select();
    await Future<void>.delayed(const Duration(seconds: 15));
    app.input.menu();
    log('sign-in page left');
    return;
  }
  if (mode == 'now') app.openNowPlaying();
  for (final q in hits) {
    try {
      final found = await app.music.search(q);
      final t = found.first;
      final watch = Stopwatch()..start();
      Duration? first;
      app.play([t], 0);
      while (watch.elapsed < Duration(seconds: each)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final s = app.player.state.value;
        if (first == null && s.status == PlayerStatus.playing && app.player.position.value > Duration.zero) {
          first = watch.elapsed;
        }
        if (s.status == PlayerStatus.failed) break;
      }
      final s = app.player.state.value;
      log('$q | ${t.id} | ${t.title} | ${s.status.name} at ${app.player.position.value.inSeconds}s of '
          '${app.player.duration.value.inSeconds}s | first sound ${first?.inMilliseconds} ms | '
          '${s.failure?.message ?? ''} ${s.failure?.cause ?? ''}');
    } catch (e) {
      log('$q | search failed: $e');
    }
  }
  log('done');
}
