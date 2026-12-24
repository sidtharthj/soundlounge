/// The one place where sources touch the network. Every error leaves as an [AppFailure], and
/// every audio response has its type checked after redirects.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/models.dart';

/// Returns the bare lower-case type, or fails when it is not audio.
/// Playlist types such as `audio/mpegurl` are refused too: they point at other streams that
/// this check would never see, and those can hold video.
String requireAudio(String? mimeType) {
  final type = (mimeType ?? '').split(';').first.trim().toLowerCase();
  if (type.startsWith('audio/') && !type.contains('mpegurl') && !type.contains('scpls')) return type;
  throw AppFailure(FailureKind.unavailable, 'This song is not available as audio only.', type);
}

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

/// Trimmed text of a JSON value that may be a string, number or list of strings. Null when empty.
String? textOf(Object? value) {
  final v = value is List ? value.whereType<String>().join(', ') : value;
  if (v is! String && v is! num) return null;
  final text = '$v'.trim();
  return text.isEmpty ? null : text;
}

/// The JSON objects in [value], ignoring anything else.
Iterable<Map<String, Object?>> objectsIn(Object? value) =>
    value is List ? value.whereType<Map<String, Object?>>() : const [];

class SourceHttp {
  /// Closes [client] only when it was created here.
  SourceHttp(
    this.service, {
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    this.retryDelay = const Duration(milliseconds: 300),
  })  : _client = client ?? http.Client(),
        _owned = client == null;

  /// Name used in error sentences, for example 'Audius'.
  final String service;
  final Duration timeout;
  final Duration retryDelay;
  final http.Client _client;
  final bool _owned;

  void close() {
    if (_owned) _client.close();
  }

  Future<Map<String, Object?>> getJson(Uri url) async {
    final bytes = await _attempt(url, const {'Accept': 'application/json'}, (r) => r.stream.toBytes());
    try {
      // Decoded by hand: package:http would assume Latin-1 when the charset is missing.
      final json = jsonDecode(utf8.decode(bytes));
      if (json is Map<String, Object?>) return json;
      throw const FormatException('not an object');
    } on FormatException catch (e) {
      throw AppFailure(FailureKind.unknown, '$service sent an answer this app could not read.', e);
    }
  }

  /// Checks that [url] is audio and finds its size by asking for a single byte.
  Future<({String mimeType, int length})> probeAudio(Uri url) async {
    final r = await _open(url, const {'Range': 'bytes=0-0'});
    _discard(r);
    final type = requireAudio(r.headers['content-type']);
    final length = r.statusCode == 206
        ? int.tryParse(r.headers['content-range']?.split('/').last ?? '')
        : r.contentLength;
    if (length == null || length <= 0) {
      throw AppFailure(FailureKind.unavailable, '$service has no playable audio for this song.');
    }
    return (mimeType: type, length: length);
  }

  /// Bytes for [start, end) of an audio address.
  Stream<List<int>> readAudio(Uri url, {int start = 0, int? end, Map<String, String> headers = const {}}) async* {
    if (start < 0) start = 0;
    if (end != null && end <= start) return;
    final http.StreamedResponse r;
    try {
      r = await _open(url, {...headers, 'Range': 'bytes=$start-${end == null ? '' : end - 1}'});
    } on AppFailure catch (e) {
      if (e.cause == 416) return; // nothing exists past the end
      rethrow;
    }
    try {
      requireAudio(r.headers['content-type']);
    } on AppFailure {
      _discard(r);
      rethrow;
    }
    // A server that ignores Range answers 200 with the whole file.
    var skip = r.statusCode == 206 ? 0 : start;
    var left = end == null ? null : end - start;
    try {
      await for (var chunk in r.stream.timeout(timeout)) {
        if (skip >= chunk.length) {
          skip -= chunk.length;
          continue;
        }
        if (skip > 0) {
          chunk = chunk.sublist(skip);
          skip = 0;
        }
        if (left != null) {
          if (chunk.length > left) chunk = chunk.sublist(0, left);
          left -= chunk.length;
        }
        yield chunk;
        if (left == 0) return;
      }
    } catch (e) {
      throw failureFor(e);
    }
  }

  AppFailure failureFor(Object error) => errorFailure(service, error);

  AppFailure failureForStatus(int status) => statusFailure(service, status);

  static AppFailure errorFailure(String service, Object error) => switch (error) {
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
  static AppFailure statusFailure(String service, int status, [Object? cause]) => switch (status) {
        429 => AppFailure(FailureKind.rateLimited, '$service is getting too many requests, so wait a few minutes.', cause ?? status),
        401 || 403 || 451 => AppFailure(FailureKind.blocked, '$service refused this request.', cause ?? status),
        >= 500 => AppFailure(FailureKind.unavailable, '$service is having trouble right now, so try again later.', cause ?? status),
        _ => AppFailure(FailureKind.unavailable, '$service could not find this.', cause ?? status),
      };

  Future<http.StreamedResponse> _open(Uri url, Map<String, String> headers) => _attempt(url, headers, (r) async => r);

  /// One retry, and only for network trouble or a 5xx answer. A refusal is final.
  Future<T> _attempt<T>(Uri url, Map<String, String> headers, Future<T> Function(http.StreamedResponse) use) async {
    for (var last = false;; last = true) {
      try {
        final r = await _follow(url, headers);
        if (r.statusCode >= 400) {
          _discard(r);
          if (r.statusCode < 500 || last) throw failureForStatus(r.statusCode);
        } else {
          return await use(r).timeout(timeout);
        }
      } on Exception catch (e) {
        final transient =
            (e is IOException && e is! TlsException) || e is http.ClientException || e is TimeoutException;
        if (last || !transient) throw failureFor(e);
      }
      await Future<void>.delayed(retryDelay);
    }
  }

  /// Redirects are followed here so that the final answer is the one whose type gets checked,
  /// whichever client is in use, and so that no hop leaves https.
  Future<http.StreamedResponse> _follow(Uri url, Map<String, String> headers) async {
    for (var hop = 0; hop < 6; hop++) {
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers.addAll(headers);
      final pending = _client.send(request);
      final r = await pending.timeout(timeout, onTimeout: () {
        pending.then(_discard, onError: (_) {}); // free the connection if it answers late
        throw TimeoutException('no answer', timeout);
      });
      final next = r.headers['location'];
      if (!const {301, 302, 303, 307, 308}.contains(r.statusCode) || next == null) return r;
      _discard(r);
      url = url.resolve(next);
      if (url.isScheme('http')) url = url.replace(scheme: 'https');
      if (!url.isScheme('https')) throw failureForStatus(404);
    }
    throw AppFailure(FailureKind.unavailable, '$service sent this request in circles.');
  }

  static void _discard(http.StreamedResponse r) => r.stream.listen(null, onError: (_) {}).cancel().ignore();
}
