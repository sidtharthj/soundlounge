import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/source/file_source.dart';
import 'package:soundlounge/source/sources.dart';

import 'fakes.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('file_source'));
  tearDown(() => dir.delete(recursive: true));

  FileSource source(String path) => FileSource((id) => id == 'file:1'
      ? Track(id: id, title: 't', artist: 'a', duration: const Duration(seconds: 1), link: path)
      : null);

  test('reads ranges of a file with a non-Latin name', () async {
    final file = File('${dir.path}/песня #1.mp3')..writeAsBytesSync(List.generate(50, (i) => i));
    final s = source(file.path);
    final ref = await s.resolveAudio('file:1');
    expect((ref.mimeType, ref.contentLength, ref.bitrate), ('audio/mpeg', 50, 400));
    expect(await collect(s.readAudio(ref, start: 5, end: 8)), [5, 6, 7]);
    expect(await collect(s.readAudio(ref)), hasLength(50));
    file.deleteSync();
    await expectLater(s.readAudio(ref).toList(), failsWith(FailureKind.unavailable));
  });

  test('missing, unknown, empty and video files are refused', () async {
    await expectLater(source('${dir.path}/gone.mp3').resolveAudio('file:1'), failsWith(FailureKind.unavailable));
    await expectLater(source('x').resolveAudio('file:2'), failsWith(FailureKind.unavailable));
    for (final name in ['a.mp3', 'a.mp4', 'a.mkv', 'a.webm', 'noextension']) {
      final file = File('${dir.path}/$name')..writeAsBytesSync(name == 'a.mp3' ? [] : [1]);
      await expectLater(source(file.path).resolveAudio('file:1'), failsWith(FailureKind.unavailable), reason: name);
    }
  });

  test('registry', () async {
    final r = createSources(client: FakeHost((_) => throw StateError('no requests')).client);
    expect(r.all.map((s) => s.key), ['audius', 'archive', 'youtube', 'file']);
    expect(r.all.map((s) => s.canDownload), [true, true, false, false]);
    expect(r.of('archive:a/b:c.mp3').key, 'archive');
    for (final bad in ['', 'audius', 'other:1', ':1']) {
      expect(() => r.of(bad), failsWith(FailureKind.unavailable));
    }
    for (final (link, key) in [
      ('https://audius.co/a/b', 'audius'),
      ('archive.org/details/x', 'archive'),
      ('https://music.youtube.com/watch?v=x', 'youtube'),
      ('https://youtu.be/x', 'youtube'),
      ('https://notyoutube.com/watch?v=x', null),
      ('https://example.com', null),
      ('hello', null),
    ]) {
      expect(r.forLink(link)?.key, key, reason: link);
    }
    expect(await canDownloadTrack(r.of('youtube:x'), 'youtube:x'), isFalse);
    expect(await canDownloadTrack(r.of('archive:x/y'), 'archive:x/y'), isTrue);
  });
}
