/// The page of the Google sync, in every state it can be in.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/device/wheel_list.dart';
import 'package:phonl/screens/settings.dart';
import 'package:phonl/screens/sync.dart';
import 'package:phonl/sync/google_sync.dart';

import 'fakes.dart';
import 'support.dart';

class FakeSync implements Sync {
  FakeSync([SyncState s = const SyncState()]) : state = ValueNotifier(s);
  @override
  final ValueNotifier<SyncState> state;
  Completer<bool>? asked;
  final calls = <String>[];
  AppFailure? failure;

  @override
  Future<bool> signIn(void Function(SignInTask task) show) async {
    if (failure case final f?) throw f;
    show(SignInTask(page: Uri.parse('https://www.google.com/device'), code: 'ABCD-EFGH'));
    final ok = await (asked = Completer<bool>()).future;
    if (ok) state.value = on;
    return ok;
  }

  @override
  void cancel() {
    calls.add('cancel');
    if (asked case final a? when !a.isCompleted) a.complete(false);
  }

  @override
  Future<void> now() async => calls.add('now');
  @override
  Future<void> signOut() async {
    calls.add('signOut');
    state.value = const SyncState();
  }

  @override
  Future<void> deleteCopies() async {
    if (failure case final f?) throw f;
    calls.add('delete');
    state.value = const SyncState();
  }
}

final on = SyncState(on: true, sure: true, email: 'mina@example.org', last: DateTime.now());
const ended = AppFailure(FailureKind.needsVerification, 'Google has ended the sign-in.');
const offline = AppFailure(FailureKind.offline, 'You seem to be offline.');

List<String> labels(WidgetTester t) => [for (final r in t.widgetList<WheelList>(find.byType(WheelList)).last.rows) r.label];

Future<void> choose(WidgetTester t, String label) async {
  t.widgetList<WheelList>(find.byType(WheelList)).last.rows.firstWhere((r) => r.label == label).onSelect!();
  await settle(t);
}

Future<void> open(WidgetTester t, Rig r) async {
  unawaited(r.app.nav.push<void>('Google sync', (_) => const SyncScreen()));
  await settle(t);
}

void main() {
  setUpAll(loadFonts);

  testWidgets('the row is there only when this build can sync, and says how it stands', (t) async {
    var r = Rig();
    await show(t, r);
    unawaited(r.app.nav.push<void>('Settings', (_) => const SettingsScreen()));
    await settle(t);
    expect(labels(t), isNot(contains('Google sync')));
    await t.pumpWidget(const SizedBox());

    final s = FakeSync();
    r = Rig(sync: s);
    await show(t, r);
    unawaited(r.app.nav.push<void>('Settings', (_) => const SettingsScreen()));
    await settle(t);
    String? detail() => t.widgetList<WheelList>(find.byType(WheelList)).last.rows.firstWhere((r) => r.label == 'Google sync').detail;
    expect(detail(), 'Off');
    for (final (state, word) in [
      (on, 'On'),
      (on.copy(trouble: offline), 'Waiting'),
      (on.copy(trouble: ended), 'Sign in again'),
    ]) {
      s.state.value = state;
      await settle(t);
      expect(detail(), word);
    }
  });

  testWidgets('signing in, looking and stopping', (t) async {
    final s = FakeSync(), r = Rig(sync: s);
    await show(t, r);
    await open(t, r);
    await choose(t, 'Sign in with Google');
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.textContaining('google.com/device'), findsOneWidget);
    await choose(t, 'Cancel');
    expect(s.calls, ['cancel']);
    expect(labels(t).first, 'Sign in with Google');

    await choose(t, 'Sign in with Google');
    s.asked!.complete(true);
    await settle(t);
    expect(find.textContaining('mina@example.org'), findsOneWidget);
    await choose(t, 'Sync now');
    expect(s.calls.last, 'now');
    await choose(t, 'Stop on this device');
    await choose(t, 'Go back');
    expect(s.calls, isNot(contains('signOut')));
    await choose(t, 'Stop on this device');
    await choose(t, 'Stop on this device');
    expect(s.calls.last, 'signOut');
    expect(labels(t).first, 'Sign in with Google');
  });

  testWidgets('deleting asks first, and says when it did not work', (t) async {
    final s = FakeSync(on), r = Rig(sync: s);
    await show(t, r);
    await open(t, r);
    await choose(t, 'Delete it at Google');
    await choose(t, 'Go back');
    expect(s.calls, isEmpty);
    s.failure = offline;
    await choose(t, 'Delete it at Google');
    await choose(t, 'Delete it at Google');
    expect(find.textContaining('You seem to be offline.'), findsOneWidget);
    expect(s.state.value.on, isTrue);
    s.failure = null;
    await choose(t, 'Delete it at Google');
    await choose(t, 'Delete it at Google');
    expect(s.calls, ['delete']);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('a failed sign-in can be tried again, and leaving the page cancels it', (t) async {
    final s = FakeSync()..failure = offline, r = Rig(sync: s);
    await show(t, r);
    await open(t, r);
    await choose(t, 'Sign in with Google');
    expect(find.textContaining('You seem to be offline.'), findsOneWidget);
    s.failure = null;
    await choose(t, 'Try again');
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    r.app.input.menu();
    await settle(t);
    expect(s.calls, ['cancel']);
    expect(t.takeException(), isNull);
  });

  testWidgets('when Google has ended it, only signing in is offered', (t) async {
    final s = FakeSync(on.copy(trouble: ended)), r = Rig(sync: s);
    await show(t, r);
    await open(t, r);
    expect(labels(t), ['Sign in with Google', 'Good to know', 'Stop on this device']);
  });

  final states = {
    'off': const SyncState(),
    'on': on,
    'busy': on.copy(busy: true),
    'offline': on.copy(trouble: offline),
    'ended': on.copy(trouble: ended),
    'newer': on.copy(newer: true),
    'damaged': on.copy(damaged: true),
  };
  for (final (name, size, dpr) in const [('', Size(420, 800), 2.0), ('_small', Size(261, 408), 1.0), ('_stereo', Size(1280, 720), 1.0)]) {
    for (final e in states.entries) {
      testWidgets('picture of ${e.key}$name', (t) async {
        final r = Rig(sync: FakeSync(e.value))..fill();
        await show(t, r, size: size, dpr: dpr, still: true);
        await open(t, r);
        await shoot(t, 'sync_${e.key}$name');
        if (e.key == 'off') {
          await choose(t, 'Good to know');
          await shoot(t, 'sync_about$name');
        }
        if (e.key == 'on') {
          await choose(t, 'Delete it at Google');
          await shoot(t, 'sync_delete$name');
        }
        expect(t.takeException(), isNull);
      });
    }
  }
}
