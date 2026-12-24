import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundlounge/core/models.dart';

/// A client that answers from [answer] and remembers every request.
class FakeHost {
  FakeHost(FutureOr<http.Response> Function(http.Request r) answer) {
    client = MockClient((r) async {
      requests.add(r);
      final a = await answer(r);
      return http.Response.bytes(a.bodyBytes, a.statusCode, headers: a.headers, request: r);
    });
  }
  late final http.Client client;
  final requests = <http.Request>[];
}

http.Response json(Object? body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

http.Response redirect(String to) => http.Response('', 302, headers: {'location': to});

/// Serves [bytes] honouring Range, like the real hosts do.
http.Response media(http.Request r, List<int> bytes, {String type = 'audio/mpeg', bool ranges = true}) {
  final range = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(r.headers['Range'] ?? r.headers['range'] ?? '');
  if (range == null || !ranges) return http.Response.bytes(bytes, 200, headers: {'content-type': type});
  final from = int.parse(range[1]!);
  if (from >= bytes.length) return http.Response('', 416);
  final to = range[2]!.isEmpty ? bytes.length - 1 : int.parse(range[2]!).clamp(0, bytes.length - 1);
  return http.Response.bytes(bytes.sublist(from, to + 1), 206,
      headers: {'content-type': type, 'content-range': 'bytes $from-$to/${bytes.length}'});
}

Matcher failsWith(FailureKind kind) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', kind)
    .having((f) => f.message, 'message', matches(RegExp(r'^[A-Z].+\.$'))));

Future<List<int>> collect(Stream<List<int>> s) async => [await for (final c in s) ...c];
