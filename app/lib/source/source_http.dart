/// Reading links, and network trouble as plain sentences.
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/models.dart';

/// Turns pasted text into a web address, adding https when it was left out. Null when it is not one.
Uri? parseLink(String link) {
  final text = link.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http')) || !uri.host.contains('.')) return null;
  return uri;
}

/// [Uri.pathSegments] without empty parts; null when the percent-encoding of the
/// path or query is broken, so the query is safe to read afterwards.
List<String>? linkPath(Uri uri) {
  try {
    uri.queryParameters; // decoded on first use, which throws when broken
    return uri.pathSegments.where((s) => s.isNotEmpty).toList();
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

AppFailure errorFailure(String service, Object error) => switch (error) {
      AppFailure() => error,
      TimeoutException() =>
        AppFailure(FailureKind.offline, '$service took too long to answer, so try again in a moment.', error),
      TlsException() =>
        AppFailure(FailureKind.unknown, 'A secure connection to $service could not be made.', error),
      IOException() || http.ClientException() =>
        AppFailure(FailureKind.offline, '$service could not be reached, so check your internet connection.', error),
      _ => AppFailure(FailureKind.unknown, 'Something went wrong while talking to $service.', error),
    };

/// The status code becomes [AppFailure.cause] unless another cause is given.
AppFailure statusFailure(String service, int status, [Object? cause]) => switch (status) {
      429 => AppFailure(FailureKind.rateLimited, '$service is getting too many requests, so wait a few minutes.', cause ?? status),
      401 || 403 || 451 => AppFailure(FailureKind.blocked, '$service refused this request.', cause ?? status),
      >= 500 => AppFailure(FailureKind.unavailable, '$service is having trouble right now, so try again later.', cause ?? status),
      _ => AppFailure(FailureKind.unavailable, '$service could not find this.', cause ?? status),
    };
