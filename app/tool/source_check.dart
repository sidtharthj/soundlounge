// Live check, a handful of requests: one search, one resolve and one 64 KB read per source.
// Run from app/ with: flutter test tool/source_check.dart
// (plain `dart` cannot load it, because core/contracts.dart imports Flutter)
// It reports and never fails: a refusal is a result.
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/source/file_source.dart';
import 'package:soundlounge/source/sources.dart';

void main() => test('live sources', check, timeout: const Timeout(Duration(minutes: 5)));

Future<void> check() async {
  final dir = await Directory.systemTemp.createTemp('source_check');
  final file = File('${dir.path}/check.mp3');
  await file.writeAsBytes(List.filled(100000, 1));
  final mine =
      Track(id: 'file:check', title: 'check', artist: '-', duration: const Duration(seconds: 3), link: file.path);
  final sources = createSources(fileLookup: (id) => id == mine.id ? mine : null);
  for (final s in sources.all) {
    final clock = Stopwatch()..start();
    var step = 'search';
    try {
      final found = s is FileSource ? [mine] : await s.search('jazz', limit: 10);
      print('${s.name}: ${found.length} found in ${clock.elapsedMilliseconds} ms');
      for (final t in found.take(3)) {
        print('  ${t.title} | ${t.artist} | ${t.duration} | ${t.license} | ${t.link}');
      }
      if (found.isEmpty) continue;
      step = 'resolve';
      final ref = await s.resolveAudio(found.first.id);
      print('  resolve: ${ref.mimeType}, ${ref.contentLength} bytes, ${ref.bitrate} bps (${clock.elapsedMilliseconds} ms)');
      step = 'read';
      var bytes = 0;
      await for (final chunk in s.readAudio(ref, start: 1000, end: 1000 + 65536)) {
        bytes += chunk.length;
      }
      print('  read: $bytes of 65536 bytes (${clock.elapsedMilliseconds} ms)');
    } on AppFailure catch (e) {
      print('  $step FAILED: $e');
    } finally {
      s.close();
    }
  }
  await dir.delete(recursive: true);
}
