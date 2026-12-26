/// Where the browser hands the user back after signing in.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_links/app_links.dart';

/// Both must be entered as redirect addresses in the settings of the app at Spotify.
const spotifyDesktopAddress = 'http://127.0.0.1:8934/callback';
const spotifyAndroidAddress = 'phonl://spotify-callback';

abstract interface class Doorway {
  /// Starts listening and returns the address Spotify should send the user back to.
  Future<Uri> open();

  /// The first arrival that [expected] accepts. Others are turned away and the wait goes on.
  /// Ends with a [StateError] when the doorway is closed first.
  Future<Uri> arrival(bool Function(Uri uri) expected);
  Future<void> close();
}

/// Any page or app can knock with an address that cannot even be read. That must not end the wait.
bool _fits(Uri uri, bool Function(Uri uri) expected) {
  try {
    return expected(uri);
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

/// A tiny web server that only this computer can reach.
class LoopbackDoorway implements Doorway {
  HttpServer? _server;

  @override
  Future<Uri> open() async {
    final usual = Uri.parse(spotifyDesktopAddress);
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, usual.port);
    } on SocketException {
      // Something else sits on the usual port.
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
    _server = server;
    return usual.replace(port: server.port);
  }

  @override
  Future<Uri> arrival(bool Function(Uri uri) expected) async {
    final path = Uri.parse(spotifyDesktopAddress).path;
    await for (final r in _server!) {
      final uri = r.uri, here = r.method == 'GET' && uri.path == path;
      final ok = here && _fits(uri, expected);
      final text = !here
          ? 'There is nothing here.'
          : !ok
              ? 'This page belongs to an older sign-in. Go back to PhonL and start again.'
              : uri.queryParameters.containsKey('error')
                  ? 'You are not signed in. You can close this page.'
                  : 'Thank you. You can close this page and go back to PhonL.';
      r.response
        ..statusCode = ok ? 200 : (here ? 400 : 404)
        ..headers.contentType = ContentType.html
        ..headers.set('Cache-Control', 'no-store')
        ..headers.set('Referrer-Policy', 'no-referrer')
        ..write(_page(text));
      // Whoever else calls must not keep the sign-in waiting. The browser gets a moment for the page, and when it went
      // away, what it brought still counts.
      final sent = r.response.close().then<void>((_) {}, onError: (Object _) {});
      if (!ok) continue;
      await sent.timeout(const Duration(seconds: 2), onTimeout: () {});
      return uri;
    }
    throw StateError('closed');
  }

  static String _page(String text) => '<!doctype html><meta charset="utf-8"><title>PhonL</title>'
      '<meta name="viewport" content="width=device-width">'
      '<body style="font:20px sans-serif;margin:15vh auto;max-width:26em;padding:0 1em">'
      '<p>${const HtmlEscape().convert(text)}</p>';

  @override
  Future<void> close() async => _server?.close(force: true);
}

/// Android opens the app again through its own address.
class AppLinkDoorway implements Doorway {
  final _in = StreamController<Uri>();
  StreamSubscription<Uri>? _sub;

  @override
  Future<Uri> open() async {
    final home = Uri.parse(spotifyAndroidAddress);
    _sub = AppLinks().uriLinkStream.listen((u) {
      if (u.scheme == home.scheme && u.host == home.host) _in.add(u);
    });
    return home;
  }

  @override
  Future<Uri> arrival(bool Function(Uri uri) expected) => _in.stream.firstWhere((u) => _fits(u, expected));

  @override
  Future<void> close() async {
    await _sub?.cancel();
    unawaited(_in.close());
  }
}
