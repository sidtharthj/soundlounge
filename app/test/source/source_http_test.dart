import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/source/source_http.dart';

void main() {
  test('answers and trouble become the right kind of failure', () {
    for (final (status, kind) in [
      (429, FailureKind.rateLimited),
      (401, FailureKind.blocked),
      (403, FailureKind.blocked),
      (451, FailureKind.blocked),
      (404, FailureKind.unavailable),
      (503, FailureKind.unavailable),
    ]) {
      expect(statusFailure('YouTube', status).kind, kind, reason: '$status');
    }
    for (final (error, kind) in [
      (TimeoutException('x'), FailureKind.offline),
      (const SocketException('x'), FailureKind.offline),
      (const HandshakeException('x'), FailureKind.unknown),
      (StateError('x'), FailureKind.unknown),
    ]) {
      final f = errorFailure('YouTube', error);
      expect((f.kind, f.message.endsWith('.')), (kind, true), reason: '$error');
    }
  });

  test('links', () {
    expect(parseLink(' youtu.be/a ')?.host, 'youtu.be');
    for (final bad in ['', 'hello', 'two words.com', 'ftp://a.b/c', 'file:///c.mp3', 'http://[', 'https://']) {
      expect(parseLink(bad), isNull, reason: bad);
    }
  });
}
