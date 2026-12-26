// Plays music in the real app and says what happened: files of every kind, a mixtape with all its moves, a sync with
// another device over a pretend Google, a search while typing and a YouTube song. With a library of its own in a new
// folder, never the user's.
//   flutter run --release -t tool/player_check.dart
// Lines begin with CHECK. YouTube may turn away a computer in a data centre; that is noted, not counted as a failure.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:phonl/bring/list_files.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/desktop/desktop_window.dart';
import 'package:phonl/device/feedback.dart';
import 'package:phonl/main.dart' as real;
import 'package:phonl/screens/app.dart';
import 'package:phonl/data/local_library.dart';
import 'package:phonl/screens/deck.dart';
import 'package:phonl/sync/drive.dart';
import 'package:phonl/sync/google_sync.dart';

import '../test/sync/fake_google.dart';
import 'test_songs.dart';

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

late final IOSink _file;
void _log(String s) {
  _file.writeln('CHECK $s');
  stdout.writeln('CHECK $s');
  // Only what is printed gets into Android's log.
  // ignore: avoid_print
  if (Platform.isAndroid) print('CHECK $s');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('phonl_check').path;
  _file = File(Platform.environment['PHONL_CHECK'] ?? '$dir/log.txt').openWrite();
  PathProviderPlatform.instance = _Folders(dir);
  // A playlist from 2.4, with an own file nobody has any more: it has to become a mixtape.
  _playlist(dir);
  FlutterError.onError = (e) => _log('FAILED ${e.exceptionAsString()}');
  debugPrint = (s, {wrapWidth}) => _log('app: $s');
  openDesktopWindow();
  runApp(real.Root(start: () async {
    final app = await real.compose();
    unawaited(_run(app, dir).catchError((Object e) => _log('FAILED $e')).whenComplete(() async {
      _log('done');
      await _file.flush();
    }));
    return app;
  }));
}

void _playlist(String dir) => File('$dir/library/playlists.json')
  ..parent.createSync(recursive: true)
  ..writeAsStringSync(jsonEncode({
    'version': 1,
    'items': [
      {
        'id': 'old1',
        'title': 'From before',
        'created': DateTime(2026, 12).microsecondsSinceEpoch,
        'tracks': [for (var i = 0; i < 5; i++) {'id': 'file:$i', 'title': 'Song $i', 'artist': 'Someone', 'ms': i == 2 ? 0 : 200000}],
      },
    ],
  }));

/// A few seconds of one note.
String _note(String dir, String name, double pitch, int seconds) {
  const rate = 22050;
  final n = rate * seconds, b = ByteData(44 + n * 2);
  void text(int at, String s) => s.codeUnits.asMap().forEach((i, c) => b.setUint8(at + i, c));
  void word(int at, int v) => b.setUint32(at, v, Endian.little);
  text(0, 'RIFF');
  word(4, 36 + n * 2);
  text(8, 'WAVEfmt ');
  word(16, 16);
  b
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little);
  word(24, rate);
  word(28, rate * 2);
  b
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  word(40, n * 2);
  for (var i = 0; i < n; i++) {
    b.setInt16(44 + i * 2, (sin(2 * pi * pitch * i / rate) * 9000).round(), Endian.little);
  }
  final f = File('$dir/$name.wav')..writeAsBytesSync(b.buffer.asUint8List());
  return f.path;
}

Future<void> _run(App app, String dir) async {
  final p = app.player, deck = app.deck, moves = <DeckMove>[];
  deck.motion.addListener(() => deck.motion.value == null ? null : moves.add(deck.motion.value!.move));
  Future<bool> until(bool Function() there, int seconds) async {
    for (var i = 0; i < seconds * 20 && !there(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return there();
  }

  String now() => '${p.state.value.current?.title} ${p.state.value.status.name} at ${p.position.value.inMilliseconds} ms of '
      '${p.duration.value.inMilliseconds}${p.state.value.failure == null ? '' : ', ${p.state.value.failure!.message} ${p.state.value.failure!.cause ?? ''}'}';
  void say(String what, bool ok) => _log('${ok ? 'ok' : 'FAILED'} $what: ${now()}');
  bool moving() => p.state.value.status == PlayerStatus.playing && p.position.value > const Duration(milliseconds: 800);

  final old = app.library.mixtape('old1');
  _log('${old != null && old.songs.map((t) => t.title).join() == 'Song 0Song 1Song 2Song 3Song 4' && old.sideB.isNotEmpty ? 'ok' : 'FAILED'} '
      'the old playlist is a mixtape: ${old?.title}, ${old?.sideA.length} and ${old?.sideB.length} songs');

  // Just audible, so that the deck makes its sounds as well.
  await p.setVolume(0.03);
  await Future<void>.delayed(const Duration(seconds: 2));
  await app.library.addFiles([_note(dir, 'One', 440, 5), _note(dir, 'Two', 550, 5), _note(dir, 'Three', 660, 5)]);
  final files = {for (final t in app.library.files) t.title: t};
  _log('files: ${files.keys.join(', ')}');

  app.play([files['One']!], 0);
  app.openNowPlaying();
  say('a file plays', await until(moving, 12));
  await p.toggle();
  final at = p.position.value;
  await Future<void>.delayed(const Duration(milliseconds: 600));
  say('pause holds', p.position.value - at < const Duration(milliseconds: 150));
  await p.toggle();
  say('it ends by itself', await until(() => p.state.value.ended, 12));

  await _kinds(app, dir, until, say, now);

  // Two and Three have not been played, so nobody knows their length yet.
  final made = await app.library.createMixtape(title: 'Rainy bus rides', labelColor: 1);
  await app.library.addToMixtape(made.id, TapeSide.a, files['One']!);
  await app.library.addToMixtape(made.id, TapeSide.a, files['Two']!);
  await app.library.addToMixtape(made.id, TapeSide.b, files['Three']!);
  final tape = app.library.mixtape(made.id)!;
  _log('${tape.sideA.length == 2 && tape.sideB.length == 1 ? 'ok' : 'FAILED'} the tape has ${tape.sideA.length} and ${tape.sideB.length} songs');
  app.playTape(tape, TapeSide.a);
  say('side A plays', await until(() => moving() && deck.loaded?.side == TapeSide.a, 12));
  say('side B follows by itself', await until(() => moving() && deck.loaded?.side == TapeSide.b, 25));
  say('side B ends', await until(() => deck.ended, 12));
  deck.swap();
  say('swapped by hand', await until(() => moving() && deck.loaded?.side == TapeSide.a, 12));
  deck.swap();
  say('and back', await until(() => moving() && deck.loaded?.side == TapeSide.b, 12));
  await Future<void>.delayed(const Duration(seconds: 1));
  unawaited(deck.rewind());
  say('rewound by hand', await until(moving, 12));
  await p.setLoop(LoopMode.all);
  say('repeat goes back to side A', await until(() => moving() && deck.loaded?.side == TapeSide.a, 12));
  await p.setLoop(LoopMode.off);
  _log('moves: ${moves.map((m) => m.name).join(', ')}');

  // Every sound of the wheel, the knobs and the keys. One that cannot be played is reported by the app itself.
  for (var i = 0; i < 3; i++) {
    for (final part in SoundPart.values) {
      app.feedback
        ..setting = part
        ..sample(1);
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }
  app.feedback.setting = null;
  for (final act in [app.feedback.tick, app.feedback.press, app.feedback.keyDown, app.feedback.keyUp]) {
    act();
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  _log('ok the sounds were played');

  // A playlist from a file, as far as YouTube lets a computer look for its songs.
  final lists = readLists('Road trip.csv', utf8.encode('Track Name,Artist Name(s)\nNumb,Linkin Park\nCreep,Radiohead\n'));
  app.bring(lists.single);
  final bringing = app.bringing.value!;
  if (await until(() => !bringing.working, 40) && bringing.finished) {
    final made = await app.library.createMixtape(title: bringing.list.title, songs: bringing.songs);
    _log('${made.songs.length == 2 ? 'ok' : 'FAILED'} playlist from a file: ${[for (final t in made.songs) t.title]}');
  } else {
    _log('note playlist from a file: ${bringing.done} of ${bringing.total}, ${bringing.trouble}');
  }
  app.bring(null);

  // What a restart would find.
  final lib = app.library as LocalLibrary;
  await lib.flush();
  final again = await LocalLibrary.open(dir: Directory('$dir/library'));
  _log('${again.files.length == lib.files.length && again.mixtapes.length == lib.mixtapes.length && again.recent.length == lib.recent.length ? 'ok' : 'FAILED'} '
      'after a restart: ${again.files.length} files, ${again.mixtapes.length} mixtapes, ${again.recent.length} recent songs');

  await _sync(lib, dir, made.id, until);

  // YouTube
  try {
    final found = await app.music.search('Rick Astley Never Gonna Give You Up', limit: 5);
    _log('ok search: ${found.length} found, first ${found.first.title}');
    app.play([found.first], 0);
    final ok = await until(() => moving() || p.state.value.status == PlayerStatus.failed, 40);
    _log('${ok && moving() ? 'ok' : 'note'} YouTube plays: ${now()}');
    await Future<void>.delayed(const Duration(seconds: 4));
    _log('YouTube after a while: ${now()}');
    if (p.state.value.status == PlayerStatus.playing) await p.toggle();
  } catch (e) {
    _log('note YouTube: $e');
  }
}

/// The songs people have on their devices: every kind of file, names no address likes, and one that is broken.
Future<void> _kinds(App app, String dir, Future<bool> Function(bool Function(), int) until, void Function(String, bool) say,
    String Function() now) async {
  final p = app.player, folder = Directory('$dir/imported')..createSync();
  final paths = <String>[];
  for (final e in testSongs.entries) {
    final kind = e.key.split('.').first, path = '${folder.path}/Kind $kind.${e.key.split('.').last}';
    File(path).writeAsBytesSync(base64Decode(e.value));
    paths.add(path);
  }
  final odd = '${folder.path}/Ünï #1 100% & [日本] + it\'s.mp3';
  File(odd).writeAsBytesSync(base64Decode(testSongs['mp3.mp3']!));
  final broken = '${folder.path}/Broken.mp3';
  File(broken).writeAsBytesSync([0xff, 0xfb, 0x90, 0x44, ...List.filled(3000, 0x55)]);
  await app.library.addFiles([...paths, odd, broken]);
  final songs = app.library.files.where((t) => t.link!.contains('imported')).toList();
  _log('${songs.length == paths.length + 2 ? 'ok' : 'FAILED'} ${songs.length} songs of all kinds added');

  bool good() => p.state.value.status == PlayerStatus.playing && p.position.value > const Duration(milliseconds: 500);
  bool over() => good() || p.state.value.status == PlayerStatus.failed;
  for (final t in songs) {
    final name = t.link!.split(RegExp(r'[\\/]')).last;
    final watch = Stopwatch()..start();
    app.play([t], 0);
    await until(() => p.state.value.current == t, 2);
    await until(() => over() || p.state.value.ended, 12);
    if (name.startsWith('Broken')) {
      // Apple's player takes the few sounds it finds in it for a very short song.
      say('a broken file does not hold anything up', p.state.value.status == PlayerStatus.failed || Platform.isMacOS && p.state.value.ended);
      continue;
    }
    say('$name plays after ${watch.elapsedMilliseconds} ms', good());
    if (!good()) continue;
    final ms = p.duration.value.inMilliseconds;
    say('$name knows its length', ms > 5800 && ms < 6400);
    await p.seek(const Duration(seconds: 4));
    say('$name goes on from second 4', await until(() => p.position.value.inMilliseconds > 4300, 4) && p.position.value.inMilliseconds < 6400);
    watch.reset();
    final ended = await until(() => p.state.value.ended, 6);
    say('$name ends ${watch.elapsedMilliseconds} ms later', ended);
  }

  // Somebody turning through a list: only the last one may be heard.
  final some = songs.take(4).toList();
  for (final t in some) {
    app.play([t], 0);
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
  say('the last of four quick ones plays', await until(good, 12) && p.state.value.current == some.last);
  // Left in the middle and found again there.
  await p.toggle();
  await p.seek(const Duration(seconds: 3));
  await p.toggle();
  say('it goes on where it was put while paused',
      await until(() => good() && p.position.value.inMilliseconds > 3200, 5) && p.position.value.inMilliseconds < 5000);
  await p.toggle();
}

/// This library and that of another device, each in its own folder, over a Google that is not one.
Future<void> _sync(LocalLibrary here, String dir, String tape, Future<bool> Function(bool Function(), int) until) async {
  final google = FakeGoogle(), there = await LocalLibrary.open(dir: Directory('$dir/other/library'));
  GoogleSync of(LocalLibrary lib, String name) => GoogleSync(
        library: lib,
        cloud: GoogleDrive(clientId: 'id', clientSecret: 'secret', client: google.client, wait: (_) async {}),
        dir: Directory('$dir/$name/sync'),
        settle: const Duration(milliseconds: 200),
      );
  void say(String what, bool ok, [String more = '']) => _log('${ok ? 'ok' : 'FAILED'} sync: $what $more');
  var a = of(here, 'this');
  final b = of(there, 'other');
  await a.start();
  await b.start();
  final signed = await a.signIn((_) {}) && await b.signIn((_) {});
  await a.now();
  // The first round of this one may have been over before the other had written anything.
  await b.now();
  await b.now();
  final songs = here.mixtape(tape)!.songs;
  say('the other device has the mixtapes', signed && there.mixtapes.length == here.mixtapes.length,
      '${there.mixtapes.length} of ${here.mixtapes.length}, ${a.state.value.trouble?.message} ${b.state.value.trouble?.message}');
  say('with their songs', there.mixtape(tape)?.songs.map((t) => t.title).join() == songs.map((t) => t.title).join());

  // By itself, without anybody pressing anything.
  await there.saveMixtape(there.mixtape(tape)!.copyWith(title: 'Renamed there'));
  await until(() => b.state.value.busy, 3);
  await until(() => !b.state.value.busy, 5);
  await a.now();
  say('a new name comes back', here.mixtape(tape)?.title == 'Renamed there', '${here.mixtape(tape)?.title}');

  // The sign-in has to be there after a restart, from wherever this system keeps it.
  a.dispose();
  a = of(here, 'this');
  await a.start();
  say('still signed in after a restart', a.state.value.on);
  await here.saveMixtape(here.mixtape(tape)!.copyWith(title: 'Rainy bus rides'));
  await a.now();
  await b.now();
  say('and it goes on', there.mixtape(tape)?.title == 'Rainy bus rides' && google.files.length == 2, '${a.state.value.trouble?.message}');
  await a.signOut();
  say('and it can be stopped', !File('$dir/this/sync/pass').existsSync() && here.mixtape(tape) != null);
  a.dispose();
  b.dispose();
  await there.close();
}
