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

Matcher failsWith(FailureKind kind) => throwsA(isA<AppFailure>()
    .having((f) => f.kind, 'kind', kind)
    .having((f) => f.message, 'message', matches(RegExp(r'^[A-Z].+\.$'))));
