/// The system's web view, holding YouTube's pages. The only file that knows which package draws it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';
import 'package:webview_all_android/webview_all_android.dart';
import 'package:webview_all_windows/webview_all_windows.dart';

import '../core/models.dart';
import '../data/app_folder.dart';
import 'player_page.dart';
import 'youtube_stage.dart';

/// What the player needs from a web view. Tests replace it with a fake.
abstract interface class PlayerWeb {
  Future<void> run(String script);
  Widget build();
  Future<void> close();
}

typedef OpenPlayerWeb = Future<PlayerWeb> Function(void Function(Map<String, Object?> event) onEvent);

Future<Directory> _profile() async => Directory(p.join((await appFolder()).path, 'web'));

/// Lies beside the browser's folder once the user has signed out.
File _forgetNote(Directory profile) => File('${profile.path}.forget');

/// Signing out clears cookies and websites' data, but not the list of visited pages or what was typed
/// into forms. The browser holds those files open, so its whole folder goes before the next start.
@visibleForTesting
Future<void> dropForgottenProfile(Directory profile) async {
  final note = _forgetNote(profile), old = Directory('${profile.path}.old');
  try {
    if (await old.exists()) await old.delete(recursive: true);
    if (!await note.exists()) return;
    // All of it or, when something still uses it, nothing until next time.
    if (await profile.exists()) await profile.rename(old.path);
    if (await old.exists()) await old.delete(recursive: true);
    await note.delete();
  } on FileSystemException catch (e) {
    debugPrint('The old browser data could not be removed yet: $e');
  }
}

Future<void>? _dropped;

Future<void> _prepare() async {
  if (!Platform.isWindows) return;
  if (await WindowsWebViewController.getWebViewVersion() == null) {
    throw const AppFailure(FailureKind.unavailable,
        'YouTube needs Microsoft Edge WebView2, which this computer does not have. Install it from Microsoft, then try again.');
  }
  final profile = await _profile();
  await (_dropped ??= dropForgottenProfile(profile));
  await WindowsWebViewController.ensureEnvironment(
    userDataPath: profile.path,
    // Songs are started with the wheel, which the page cannot tell from starting by itself.
    additionalArguments: '--autoplay-policy=no-user-gesture-required',
  );
}

Future<WebViewController> _newView([
  PlatformWebViewControllerCreationParams params = const PlatformWebViewControllerCreationParams(
      mediaPlaybackPolicy: WebViewMediaPlaybackPolicy.allowWithoutUserGesture),
]) async {
  await _prepare();
  final view = WebViewController.fromPlatformCreationParams(params);
  try {
    await view.setJavaScriptMode(JavaScriptMode.unrestricted);
    // Neither YouTube's player nor a sign-in needs the camera or the microphone. Left alone, some systems ask the user.
    await view.platform.setOnPlatformPermissionRequest((r) => r.deny().ignore());
    // On the Mac nothing is downloaded unless the app takes care of it.
    if (!Platform.isMacOS) {
      await view.setDownloadDelegate(
          WebViewDownloadDelegate(onDownloadRequest: (_) => const WebViewDownloadDecision.cancel()));
    }
    if (view.platform case final AndroidWebViewController android) {
      await android.setAllowFileAccess(false);
      await android.setAllowContentAccess(false);
      await android.setGeolocationEnabled(false);
      await android.setMixedContentMode(MixedContentMode.neverAllow);
    }
    return view;
  } catch (_) {
    view.platform.closeWebViewSession().ignore();
    rethrow;
  }
}

/// Any site, because adverts lead anywhere, but only a safe connection. Never another app's own scheme.
@visibleForTesting
bool mayOpenOutside(Uri? url) =>
    url != null && url.isScheme('https') && url.host.isNotEmpty && url.userInfo.isEmpty;

final _sinceOpened = Stopwatch();

/// At most one a second, so that no page can fill the screen with windows.
void _openOutside(Uri? url) {
  if (!mayOpenOutside(url) || _sinceOpened.isRunning && _sinceOpened.elapsed < const Duration(seconds: 1)) return;
  _sinceOpened
    ..reset()
    ..start();
  launchUrl(url!, mode: LaunchMode.externalApplication).ignore();
}

/// Windows the user asked for open in their own browser. Those a page opens by itself do not.
Future<void> _newWindow(WebViewNewWindowRequest<WebViewController> r) async {
  final url = r.url;
  await r.reject();
  if (r.isUserGesture ?? true) _openOutside(url);
}

/// What the page around the player said, or null when it was somebody else or makes no sense. On Android
/// the frames inside it, YouTube's and those of its adverts, can speak here too.
@visibleForTesting
Map<String, Object?>? playerEvent(JavaScriptMessage m) {
  if (m.isMainFrame == false || m.message.length > 1000) return null;
  try {
    final said = jsonDecode(m.message);
    return said is Map<String, Object?> ? said : null;
  } on FormatException {
    return null;
  }
}

class SystemPlayerWeb implements PlayerWeb {
  SystemPlayerWeb._(this._view);
  final WebViewController _view;

  static Future<PlayerWeb> open(void Function(Map<String, Object?> event) onEvent) async {
    final view = await _newView();
    try {
      await view.setBackgroundColor(const Color(0xFF000000));
      // YouTube's player is a frame in our page. Android keeps the user's sign-in from it unless told otherwise.
      if (view.platform case final AndroidWebViewController android) {
        await AndroidWebViewCookieManager(const PlatformWebViewCookieManagerCreationParams())
            .setAcceptThirdPartyCookies(android, true);
      }
      await view.addJavaScriptChannel('Host', onMessageReceived: (m) {
        if (playerEvent(m) case final said?) onEvent(said);
      });
      await view.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) {
          if (!r.isMainFrame || r.url == youTubeAppPage || r.url == 'about:blank') {
            return NavigationDecision.navigate;
          }
          _openOutside(Uri.tryParse(r.url));
          return NavigationDecision.prevent;
        },
      ));
      // The YouTube logo, titles and adverts lead to the user's own browser.
      await view.setNewWindowDelegate(_newWindow);
      await view.setOnProcessFailed((_) => onEvent(const {'e': 'crash'}));
      if (Platform.isWindows) {
        // WebView2 gives a page loaded as text no address, so ours is answered at its address instead.
        await view.setRequestDelegate(WebViewRequestDelegate(
          urlPatterns: const ['$youTubeAppPage*'],
          onRequest: (_) => WebViewRequestDecision.respond(WebViewResourceResponse.bytes(
              utf8.encode(youTubePlayerPage), mimeType: 'text/html', headers: const {'Content-Type': 'text/html; charset=utf-8'})),
        ));
        await view.loadRequest(Uri.parse(youTubeAppPage));
      } else {
        await view.loadHtmlString(youTubePlayerPage, baseUrl: youTubeAppPage);
      }
      return SystemPlayerWeb._(view);
    } catch (_) {
      view.platform.closeWebViewSession().ignore();
      rethrow;
    }
  }

  @override
  Future<void> run(String script) => _view.runJavaScript(script);
  @override
  Widget build() => WebViewWidget(controller: _view);
  @override
  Future<void> close() => _view.platform.closeWebViewSession();
}

final _signInStart =
    Uri.https('accounts.google.com', '/ServiceLogin', {'service': 'youtube', 'continue': 'https://www.youtube.com/'});

/// WebView2 opens a real browser window for pages that ask for one. Unlike the user's own browser, that
/// window has the same profile as the player, so a sign-in there counts here.
class BrowserSignIn implements SignInWindow {
  BrowserSignIn({required this.onSignedIn});
  final VoidCallback onSignedIn;

  /// Never on screen. It asks for the window, and looks up whether the user is signed in.
  Future<WebViewController>? _view;
  Completer<bool?>? _asked;
  bool _closed = false;

  Future<WebViewController> _open() async {
    final view = await _newView(
        const WindowsWebViewControllerCreationParams(popupWindowPolicy: WindowsPopupWindowPolicy.allow));
    void answer(bool? v) => _asked?.isCompleted == false ? _asked!.complete(v) : null;
    await view.setNavigationDelegate(NavigationDelegate(
      // Google sends those who are signed in straight on to YouTube.
      onPageStarted: (url) => signInOutcome(url) == true ? answer(true) : null,
      onPageFinished: (url) => Uri.tryParse(url)?.host == 'accounts.google.com' ? answer(false) : null,
      onWebResourceError: (e) => e.isForMainFrame ?? true ? answer(null) : null,
    ));
    return view;
  }

  @override
  Future<void> show() async {
    final view = await (_view ??= _open());
    if (_closed) return;
    await view.runJavaScript('window.open(${jsonEncode('$_signInStart')}, "_blank", "popup,width=480,height=720")');
  }

  @override
  Future<bool?> check() async {
    if (_asked case final a? when !a.isCompleted) return a.future;
    final asked = _asked = Completer<bool?>();
    try {
      final view = await (_view ??= _open());
      await view.loadRequest(_signInStart);
      final ok = await asked.future.timeout(const Duration(seconds: 20), onTimeout: () => null);
      if (ok ?? false) {
        onSignedIn();
        final note = _forgetNote(await _profile());
        if (await note.exists()) await note.delete();
      }
      return ok;
    } catch (e) {
      debugPrint('The sign-in could not be looked up: $e');
      return null;
    } finally {
      if (!asked.isCompleted) asked.complete(null);
    }
  }

  @override
  void close() {
    _closed = true;
    _view?.then((v) => v.platform.closeWebViewSession()).ignore();
  }
}

/// Tells the screen around a [SignInView] whose page it shows now, as there is no address bar.
class SignInPlace extends Notification {
  const SignInPlace(this.host);
  final String host;
}

/// Google's sign-in page, in the same browser profile as the player.
class SignInView extends StatefulWidget {
  const SignInView({super.key, required this.onDone});

  /// True when signed in, false when Google refused, null when the page did not open.
  final ValueChanged<bool?> onDone;
  @override
  State<SignInView> createState() => _SignInViewState();
}

class _SignInViewState extends State<SignInView> {
  WebViewController? _view;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final view = await _newView();
      if (!mounted) return await view.platform.closeWebViewSession();
      setState(() => _view = view);
      await view.setNavigationDelegate(NavigationDelegate(
        // Schools and companies send their users on to a sign-in page of their own, so any safe site may follow.
        onNavigationRequest: (r) => !r.isMainFrame || r.url.startsWith('https://') || r.url == 'about:blank'
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onUrlChange: (c) => _look(c.url),
        onPageStarted: _look,
      ));
      await view.setNewWindowDelegate(_newWindow);
      await view.loadRequest(_signInStart);
    } catch (e) {
      debugPrint('The sign-in page did not open: $e');
      _finish(null);
    }
  }

  void _look(String? url) {
    if (!mounted) return;
    if (Uri.tryParse(url ?? '')?.host case final host? when host.isNotEmpty) SignInPlace(host).dispatch(context);
    final to = signInOutcome(url);
    if (to != null) _finish(to);
  }

  void _finish(bool? ok) {
    if (_done || !mounted) return;
    _done = true;
    widget.onDone(ok);
  }

  @override
  void dispose() {
    _view?.platform.closeWebViewSession().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    return view == null ? const SizedBox.expand() : WebViewWidget(controller: view);
  }
}

/// True once the user is back on YouTube, false when Google refuses this kind of browser, null in between.
bool? signInOutcome(String? url) {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null || !uri.isScheme('https')) return null;
  if (const {'www.youtube.com', 'm.youtube.com'}.contains(uri.host) && uri.path == '/') return true;
  if (uri.host == 'accounts.google.com' &&
      (uri.path.contains('/signin/rejected') || uri.toString().contains('disallowed_useragent'))) {
    return false;
  }
  return null;
}

/// Throws [AppFailure] when the sign-in may still be there.
Future<void> forgetWebsites() async {
  await _prepare();
  if (Platform.isWindows) await _forgetNote(await _profile()).create();
  checkForgotten(await WebViewDataManager().clearAllWebsiteData());
}

@visibleForTesting
void checkForgotten(WebViewDataClearingResult result) {
  if (result.clearedDataTypes.contains(WebViewDataType.cookies)) return;
  throw AppFailure(FailureKind.storage,
      'Your account could not be removed from this app. Close PhonL, open it again and sign out once more.',
      result.failures);
}
