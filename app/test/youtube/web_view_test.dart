import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:soundlounge/core/models.dart';
import 'package:soundlounge/device/dithered_art.dart';
import 'package:soundlounge/youtube/player_page.dart';
import 'package:soundlounge/youtube/web_view.dart';
import 'package:webview_all/webview_all.dart';

void main() {
  test('the page may run its own script and YouTube\'s, and nothing else', () {
    final policy = RegExp(r'Content-Security-Policy" content="([^"]+)"').firstMatch(youTubePlayerPage)![1]!;
    String hashOf(String tag) {
      final code = RegExp('<$tag>(.*?)</$tag>', dotAll: true).allMatches(youTubePlayerPage).single[1]!;
      return "'sha256-${base64.encode(sha256.convert(utf8.encode(code)).bytes)}'";
    }

    expect(policy.split('; '), [
      "default-src 'none'",
      'script-src ${hashOf('script')} https://www.youtube.com',
      'frame-src https://www.youtube.com',
      'style-src ${hashOf('style')}',
      "base-uri 'none'",
      "form-action 'none'",
    ]);
    // These would be blocked by it.
    expect(youTubePlayerPage, isNot(matches(RegExp(r'<[^>]+ (on\w+|style)='))));
    expect(youTubePlayerPage, isNot(contains('\r')));
  });

  test('only the page itself is listened to', () {
    Map<String, Object?>? said(String text, {bool? main = true}) =>
        playerEvent(JavaScriptMessage(message: text, isMainFrame: main));
    expect(said('{"e":"ready","g":0}'), {'e': 'ready', 'g': 0});
    // Old Android web views cannot tell who is speaking.
    expect(said('{"e":"ready"}', main: null), isNotNull);
    expect(said('{"e":"ready"}', main: false), isNull);
    for (final bad in ['', 'ready', '[]', '1', 'null', '{"e":', '{"e":"${'x' * 1000}"}']) {
      expect(said(bad), isNull, reason: bad);
    }
  });

  test('what may open in the user\'s own browser', () {
    expect(mayOpenOutside(Uri.parse('https://www.googleadservices.com/pagead/aclk?sa=L')), isTrue);
    expect(mayOpenOutside(null), isFalse);
    for (final bad in ['http://a.test/', 'file:///c:/x.exe', 'intent://a.test/#Intent;scheme=x;end', 'javascript:alert(1)', 'ms-settings:',
        'data:text/html,x', 'https://www.google.com@evil.test/', 'https:/x', 'about:blank']) {
      expect(mayOpenOutside(Uri.parse(bad)), isFalse, reason: bad);
    }
  });

  test('covers come from YouTube only', () {
    expect(ArtStore.isCover(Uri.parse('https://img.youtube.com/vi/abcdefghijk/hqdefault.jpg')), isTrue);
    expect(ArtStore.isCover(Uri.parse('https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg')), isTrue);
    for (final bad in ['http://img.youtube.com/x', 'https://192.168.1.1/x', 'https://img.youtube.com.evil.test/x', 'https://[::1]/x',
        'https://localhost/x', 'https://img.youtube.com:8443/x', 'https://a@img.youtube.com/x', 'file:///etc/passwd', '//img.youtube.com/x']) {
      expect(ArtStore.isCover(Uri.parse(bad)), isFalse, reason: bad);
    }
  });

  test('signing out only counts when the cookies are gone', () {
    final others = WebViewDataType.values.toSet()..remove(WebViewDataType.cookies);
    checkForgotten(WebViewDataClearingResult(
        clearedDataTypes: const {WebViewDataType.cookies}, unsupportedDataTypes: others));
    for (final bad in [
      WebViewDataClearingResult(unsupportedDataTypes: WebViewDataType.values.toSet()),
      WebViewDataClearingResult(clearedDataTypes: others, failures: const {WebViewDataType.cookies: 'locked'}),
    ]) {
      expect(() => checkForgotten(bad), throwsA(isA<AppFailure>().having((f) => f.message, 'message', endsWith('.'))));
    }
  });

  group('the browser\'s folder', () {
    late Directory root, web;
    setUp(() {
      root = Directory.systemTemp.createTempSync('web');
      web = Directory(p.join(root.path, 'web'));
      File(p.join(web.path, 'Default', 'History')).createSync(recursive: true);
    });
    tearDown(() => root.deleteSync(recursive: true));
    List<String> left() => [for (final f in root.listSync()) p.basename(f.path)]..sort();

    test('stays while the user is signed in', () async {
      await dropForgottenProfile(web);
      expect(File(p.join(web.path, 'Default', 'History')).existsSync(), isTrue);
    });

    test('is gone after signing out, with what an earlier try left', () async {
      File(p.join(root.path, 'web.forget')).createSync();
      File(p.join(root.path, 'web.old', 'Cookies')).createSync(recursive: true);
      await dropForgottenProfile(web);
      expect(left(), isEmpty);
    });

    test('what an earlier try left goes even after signing in again', () async {
      File(p.join(root.path, 'web.old', 'Cookies')).createSync(recursive: true);
      await dropForgottenProfile(web);
      expect(left(), ['web']);
    });

    test('is tried again next time while something uses it', () async {
      File(p.join(root.path, 'web.forget')).createSync();
      final open = File(p.join(web.path, 'Default', 'History')).openSync();
      await dropForgottenProfile(web);
      open.closeSync();
      expect(left(), contains('web.forget'));
      await dropForgottenProfile(web);
      expect(left(), isEmpty);
    }, testOn: 'windows');
  });
}
