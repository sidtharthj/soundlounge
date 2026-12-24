import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/source/source_http.dart';

import 'fakes.dart';

void main() {
  final url = Uri.parse('https://a.test/x');
  final bytes = List.generate(100, (i) => i);
  SourceHttp helper(FakeHost f, {Duration timeout = const Duration(seconds: 5)}) =>
      SourceHttp('Test', client: f.client, retryDelay: Duration.zero, timeout: timeout);

  group('errors', () {
    for (final (status, kind) in [
      (401, FailureKind.blocked),
      (403, FailureKind.blocked),
      (404, FailureKind.unavailable),
      (429, FailureKind.rateLimited),
    ]) {
      test('$status is ${kind.name} and is never retried', () async {
        final f = FakeHost((_) => http.Response('', status));
        await expectLater(helper(f).getJson(url), failsWith(kind));
        await expectLater(helper(f).probeAudio(url), failsWith(kind));
        expect(f.requests, hasLength(2));
      });
    }

    test('5xx is retried once', () async {
      final f = FakeHost((_) => http.Response('', 503));
      await expectLater(helper(f).getJson(url), failsWith(FailureKind.unavailable));
      expect(f.requests, hasLength(2));
    });

    test('offline is retried once, and a recovered connection succeeds', () async {
      final f = FakeHost((_) => throw const SocketException('no route'));
      await expectLater(helper(f).getJson(url), failsWith(FailureKind.offline));
      expect(f.requests, hasLength(2));

      var calls = 0;
      final g = FakeHost((_) => calls++ == 0 ? throw http.ClientException('reset') : json({'ok': 1}));
      expect(await helper(g).getJson(url), {'ok': 1});
    });

    test('a bad certificate is not retried', () async {
      final f = FakeHost((_) => throw const HandshakeException('bad'));
      await expectLater(helper(f).getJson(url), failsWith(FailureKind.unknown));
      expect(f.requests, hasLength(1));
    });

    test('a server that never answers times out', () async {
      final f = FakeHost((_) => Completer<http.Response>().future);
      await expectLater(
          helper(f, timeout: const Duration(milliseconds: 20)).getJson(url), failsWith(FailureKind.offline));
    });

    test('malformed or unexpected JSON', () async {
      for (final body in ['<html>', '{"a":', '[1]', '', 'null']) {
        await expectLater(helper(FakeHost((_) => http.Response(body, 200))).getJson(url), failsWith(FailureKind.unknown));
      }
    });
  });

  group('audio only', () {
    test('requireAudio', () {
      expect(requireAudio('Audio/MPEG; charset=x'), 'audio/mpeg');
      for (final bad in [null, '', 'video/mp4', 'text/html', 'application/octet-stream', 'audio/mpegurl', 'audio/x-mpegurl']) {
        expect(() => requireAudio(bad), failsWith(FailureKind.unavailable), reason: '$bad');
      }
    });

    test('video is refused, directly and behind a redirect', () async {
      final f = FakeHost((r) => r.url.path == '/x' ? redirect('https://b.test/v') : media(r, bytes, type: 'video/mp4'));
      for (final address in [url, Uri.parse('https://b.test/v')]) {
        await expectLater(helper(f).probeAudio(address), failsWith(FailureKind.unavailable));
        await expectLater(helper(f).readAudio(address).toList(), failsWith(FailureKind.unavailable));
      }
    });

    test('an audio label on the redirect itself does not count', () async {
      final f = FakeHost((r) => r.url.path == '/x'
          ? http.Response('', 302, headers: {'location': '/v', 'content-type': 'audio/mpeg'})
          : media(r, bytes, type: 'video/mp4'));
      await expectLater(helper(f).probeAudio(url), failsWith(FailureKind.unavailable));
    });
  });

  test('redirects keep the range, stay on https and do not loop for ever', () async {
    final f = FakeHost((r) => r.url.path == '/x' ? redirect('http://b.test/a') : media(r, bytes));
    expect(await helper(f).probeAudio(url), (mimeType: 'audio/mpeg', length: 100));
    expect(f.requests.last.url, Uri.parse('https://b.test/a'));
    expect(f.requests.last.headers['Range'], 'bytes=0-0');
    await expectLater(helper(FakeHost((_) => redirect('/x'))).probeAudio(url), failsWith(FailureKind.unavailable));
  });

  for (final ranges in [true, false]) {
    test('readAudio returns exactly [start, end) when the server ${ranges ? 'honours' : 'ignores'} Range', () async {
      final h = helper(FakeHost((r) => media(r, bytes, ranges: ranges)));
      expect(await collect(h.readAudio(url)), bytes);
      expect(await collect(h.readAudio(url, start: 10, end: 20)), bytes.sublist(10, 20));
      expect(await collect(h.readAudio(url, start: 95)), bytes.sublist(95));
      expect(await collect(h.readAudio(url, start: 20, end: 20)), isEmpty);
      expect(await collect(h.readAudio(url, start: 100)), isEmpty);
    });
  }

  test('links', () {
    expect(parseLink(' audius.co/a/b ')?.host, 'audius.co');
    for (final bad in ['', 'hello', 'two words.com', 'ftp://a.b/c', 'file:///c.mp3', 'http://[', 'https://']) {
      expect(parseLink(bad), isNull, reason: bad);
    }
  });
}
