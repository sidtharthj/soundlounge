/// The same library on all of the user's devices, through their own Google account.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../bring/wanted.dart';
import '../core/models.dart';
import '../device/pixel.dart';
import '../device/wheel_list.dart';
import '../sync/google_sync.dart';
import 'app.dart';
import 'bring.dart' show SignInTaskView;
import 'settings.dart' show PlainPage;

/// For the row in the settings.
String syncWord(SyncState s) => switch (s) {
      SyncState(on: false) => 'Off',
      SyncState(mustSignIn: true) => 'Sign in again',
      SyncState(trouble: final AppFailure _) => 'Waiting',
      _ => 'On',
    };

String _ago(DateTime then) => switch (DateTime.now().difference(then)) {
      Duration(inMinutes: < 1) => 'just now',
      Duration(inMinutes: < 60 && final n) => '${count(n, 'minute')} ago',
      Duration(inHours: < 48 && final n) => '${count(n, 'hour')} ago',
      Duration(inDays: final n) => '$n days ago',
    };

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});
  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late final App _app = AppScope.of(context);
  late final Sync _sync = _app.sync!;
  SignInTask? _task;
  bool _asking = false;
  Object? _error;

  Future<void> _signIn() async {
    if (_asking) return;
    setState(() {
      _asking = true;
      _error = null;
    });
    Object? error;
    var ok = false;
    try {
      ok = await _sync.signIn((task) {
        if (mounted) setState(() => _task = task);
      });
    } catch (e) {
      if (e is! AppFailure) debugPrint('$e');
      error = e;
    }
    if (!mounted) return;
    setState(() {
      _task = null;
      _asking = false;
      _error = error;
    });
    if (error == null) _app.nav.say(ok ? 'Signed in. Do the same on your other devices.' : 'You are not signed in.');
  }

  Future<bool> _sure(String title, String text, String yes) async =>
      await _app.nav.push<bool>(
          title,
          (_) => WheelList(
                header: MessagePanel(glyph: Glyph.warn, title: title, text: text),
                back: false,
                rows: [
                  WheelRow('Go back', onSelect: () => _app.nav.pop(false)),
                  WheelRow(yes, onSelect: () => _app.nav.pop(true)),
                ],
              )) ??
      false;

  Future<void> _stop() async {
    if (!await _sure('Stop here?', 'This device keeps everything it has, and no longer hears of changes on the others.',
        'Stop on this device')) {
      return;
    }
    await _app.attempt(_sync.signOut, done: 'This device is on its own now.');
  }

  Future<void> _delete() async {
    if (!await _sure(
        'Delete it?',
        'This removes PhonL\'s copy from your Google account and stops here. Nothing is lost on your devices. Stop on the '
            'others first, or they put it back.',
        'Delete it at Google')) {
      return;
    }
    await _app.attempt(_sync.deleteCopies, done: 'Your Google account holds nothing of PhonL any more.');
  }

  @override
  void dispose() {
    if (_asking) _sync.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _sync.state,
        builder: (_, s, _) {
          if (_task case final task?) return SignInTaskView(service: 'Google', task: task, cancel: _sync.cancel);
          if (_asking) {
            return const WheelList(
                key: ValueKey('busy'),
                header: MessagePanel(busy: true, title: 'One moment', text: 'Asking Google for a sign-in.'),
                rows: []);
          }
          if (_error case final e?) {
            return WheelList(
              key: const ValueKey('error'),
              header: MessagePanel(glyph: Glyph.warn, title: 'That did not work', text: plain(e)),
              rows: [WheelRow('Try again', onSelect: _signIn)],
            );
          }
          if (!s.on) {
            return WheelList(
              key: const ValueKey('off'),
              header: const MessagePanel(
                title: 'The same everywhere',
                text: 'Your mixtapes, likes, recent songs, searches and settings, on every device where you sign in. They are kept in a '
                    'folder of PhonL\'s own in your Google account, and PhonL can see nothing else there.',
              ),
              rows: [
                WheelRow('Sign in with Google', chevron: true, onSelect: _signIn),
                WheelRow('Good to know', chevron: true, onSelect: () => _app.nav.push<void>('Good to know', (_) => const _About())),
              ],
            );
          }
          final last = s.last == null ? 'It has not worked yet.' : 'Last time: ${_ago(s.last!)}.';
          return WheelList(
            key: ValueKey(s.mustSignIn),
            header: switch (s) {
              SyncState(mustSignIn: true, :final trouble?) =>
                MessagePanel(glyph: Glyph.warn, title: 'Sign in again', text: '${trouble.message} Nothing is lost. $last'),
              SyncState(busy: true) => const MessagePanel(busy: true, title: 'Syncing', text: 'Your devices are being brought together.'),
              SyncState(:final trouble?) => MessagePanel(
                  glyph: trouble.kind == FailureKind.offline ? Glyph.noSignal : Glyph.warn,
                  title: 'Not right now',
                  text: '${trouble.message} It goes on by itself. $last'),
              SyncState(newer: true) => const MessagePanel(
                  glyph: Glyph.warn,
                  title: 'Update this one',
                  text: 'Another device has a newer PhonL, and its changes cannot be read here. See Settings, Updates.'),
              SyncState(damaged: true) => const MessagePanel(
                  glyph: Glyph.warn,
                  title: 'One copy is damaged',
                  text: 'What another device has left at Google cannot be read, so it is missing here. All else is the same. To put it '
                      'right, delete it at Google and sign in again on every device.'),
              _ => MessagePanel(
                  glyph: s.sure ? Glyph.check : null,
                  title: s.sure ? 'All the same' : 'One moment',
                  text: [if (s.email != null) 'Signed in as ${s.email}.', last].join(' ')),
            },
            rows: [
              if (s.mustSignIn)
                WheelRow('Sign in with Google', chevron: true, onSelect: _signIn)
              else
                WheelRow('Sync now', onSelect: () => unawaited(_sync.now())),
              WheelRow('Good to know', chevron: true, onSelect: () => _app.nav.push<void>('Good to know', (_) => const _About())),
              WheelRow('Stop on this device', onSelect: _stop),
              if (!s.mustSignIn) WheelRow('Delete it at Google', onSelect: _delete),
            ],
          );
        },
      );
}

class _About extends StatelessWidget {
  const _About();
  @override
  Widget build(BuildContext context) => const PlainPage([
        ('When', 'A few seconds after you change something, when PhonL opens, and every five minutes while it is open.'),
        ('At the same time', 'If you change a mixtape on two devices, both changes count. The first time, nothing is removed anywhere.'),
        ('Your own files', 'Music files are not sent. A song of yours on a mixtape plays on another device once you add the same song there '
            'under My files.'),
        ('Stays here', 'The volume, the queue and your YouTube sign-in. Phones and computers each have their own sound levels.'),
      ]);
}
