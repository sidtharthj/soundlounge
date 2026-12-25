/// The user's YouTube account. Signing in happens on Google's own page, and nothing here sees it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../desktop/desktop_window.dart';
import '../device/device_nav.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../youtube/web_view.dart' show SignInPlace;
import '../youtube/youtube_stage.dart';
import 'app.dart';

/// Kept per system and left out of backups, because the sign-in itself stays on this device.
String get _key => 'account.${defaultTargetPlatform.name}';

/// What Google's page said last. Google may have ended the sign-in since, which only its player notices.
bool signedIn(App app) => app.library.setting(_key, false);

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  void _signIn(App app, YouTubeStage stage) {
    final window = stage.signInWindow();
    void done(bool? ok) {
      app.nav.pop();
      app.nav.say(switch (ok) {
        true => window == null ? 'You are signed in to YouTube.' : 'You are signed in. The other window can be closed.',
        false => 'Google refused to sign you in from this app. Songs still play as a guest.',
        null => 'The sign-in page could not be opened. Try again in a moment.',
      });
      if (ok ?? false) app.attempt(() => app.library.setSetting(_key, true));
    }

    app.nav.push<void>(
        'Sign in to YouTube',
        (_) => window == null
            ? SignInScreen(stage: stage, onDone: done)
            : SignInWindowScreen(window: window, onDone: done),
        name: window == null ? 'signin' : null);
  }

  Future<void> _signOut(App app, YouTubeStage stage) => app.attempt(() async {
        await stage.signOut();
        await app.library.setSetting(_key, false);
      }, done: 'This app has forgotten your YouTube account.');

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), stage = app.youtube;
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final on = signedIn(app);
        return WheelList(
          key: ValueKey(on),
          header: MessagePanel(
            title: on ? 'You are signed in' : 'You are a guest',
            text: on
                ? 'Songs play with your own YouTube account. With YouTube Premium there are no adverts.'
                : 'Sign in to play songs with your own YouTube account, for example Premium without adverts. You can also go on as a guest.',
          ),
          rows: [
            if (stage != null) ...[
              WheelRow(on ? 'Sign in again' : 'Sign in to YouTube',
                  sub: on ? 'If songs play as a guest' : null, chevron: true, onSelect: () => _signIn(app, stage)),
              if (on) WheelRow('Sign out', sub: 'Forgets your account on this device', onSelect: () => _signOut(app, stage)),
            ],
          ],
        );
      },
    );
  }
}

/// Waits while the user signs in in a window beside this one.
class SignInWindowScreen extends StatefulWidget {
  const SignInWindowScreen({super.key, required this.window, required this.onDone});
  final SignInWindow window;
  final ValueChanged<bool?> onDone;
  @override
  State<SignInWindowScreen> createState() => _SignInWindowScreenState();
}

class _SignInWindowScreenState extends State<SignInWindowScreen> {
  late final AppLifecycleListener _back;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // Coming back from the other window most likely means that it is done.
    _back = AppLifecycleListener(onResume: _check);
    _show();
  }

  Future<void> _show() async {
    try {
      await widget.window.show();
    } catch (e) {
      debugPrint('The sign-in window did not open: $e');
      if (mounted) widget.onDone(null);
    }
  }

  Future<void> _check({bool asked = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    final ok = await widget.window.check();
    if (!mounted) return;
    setState(() => _checking = false);
    if (ok ?? false) return widget.onDone(true);
    if (!asked) return;
    AppScope.of(context).nav.say(ok == null
        ? 'Google does not answer. Check your connection and try again.'
        : 'You are not signed in yet. Finish in the other window first.');
  }

  @override
  void dispose() {
    _back.dispose();
    widget.window.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WheelList(
        header: MessagePanel(
          title: _checking ? 'Checking...' : 'Use the new window',
          text: 'Sign in there, then come back here. It is Google\'s page: SoundLounge does not see your password.',
        ),
        rows: [
          WheelRow('I have signed in', onSelect: () => _check(asked: true)),
          WheelRow('Open the window again', onSelect: _show),
        ],
      );
}

/// Google's page needs the whole screen, a finger or mouse, and a keyboard. MENU still goes back.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.stage, required this.onDone});
  final YouTubeStage stage;
  final ValueChanged<bool?> onDone;
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final _page = widget.stage.signInPage(onDone: widget.onDone);
  String _host = 'accounts.google.com';

  // Not while the screen is being built: moving the window lays everything out again.
  @override
  void initState() {
    super.initState();
    Timer.run(() {
      if (mounted) desktopHousing?.enlarge(const Size(440, 780));
    });
  }

  @override
  void dispose() {
    Timer.run(() => desktopHousing?.shrinkBack());
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    void help([Object? _]) => app.nav.say('Use the page itself here. ${onStereo ? 'Back' : 'MENU'} goes back.');
    PageScope.of(context).page.port
      ..onTurn = help
      ..onSelect = help;
  }

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return Column(children: [
      Expanded(
        child: NotificationListener<SignInPlace>(
          onNotification: (place) {
            if (place.host != _host) setState(() => _host = place.host);
            return true;
          },
          child: _page,
        ),
      ),
      Container(
        width: double.infinity,
        color: skin.ink,
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 7),
        child: Text('This page is from ${_shortHost(_host)}. SoundLounge does not see your password.',
            style: readingText(skin.bg, size: 14), maxLines: 2),
      ),
    ]);
  }
}

/// The end of an address says whose it is, so a long one loses its start.
String _shortHost(String host) => host.length <= 34 ? host : '...${host.substring(host.length - 34)}';
