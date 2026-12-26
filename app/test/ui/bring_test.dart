/// Bringing in a playlist: from a file, from typed songs and from an account, up to the finished mixtape.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/device/wheel_list.dart';
import 'package:phonl/screens/bring.dart';
import 'package:phonl/screens/mixtapes.dart';

import 'fakes.dart';
import 'support.dart';

class FakeSearch extends FakeAccount implements SongLookup {
  int looks = 0;
  @override
  bool get canLook => signedIn;
  @override
  Future<List<Track>> look(String words) async {
    looks++;
    return [for (final s in songs) if (words.contains(s.title)) s];
  }

  @override
  Future<Map<String, Track>> videos(Set<String> ids) async => const {};
}

class FakeAccount implements ListAccount {
  FakeAccount({this.service = 'YouTube', this.code = 'ABCD-EFGH'});
  @override
  final String service;
  final String? code;
  @override
  bool signedIn = false;
  Completer<bool>? asked;
  bool forgotten = false;
  AppFailure? failure;
  WantedList? result;

  @override
  Future<bool> signIn(void Function(SignInTask) show) {
    show(SignInTask(page: Uri.parse('https://www.google.com/device'), code: code));
    return (asked = Completer()).future.then((ok) => signedIn = ok);
  }

  @override
  void cancel() {
    if (asked case final a? when !a.isCompleted) a.complete(false);
  }

  @override
  Future<List<AccountList>> lists() async => failure != null
      ? throw failure!
      : const [AccountList(id: 'LL', title: 'Liked on YouTube'), AccountList(id: '1', title: 'Road trip', count: 3)];
  @override
  Future<WantedList> songs(AccountList list, {void Function(int)? progress}) async {
    progress?.call(2);
    if (failure case final f?) throw f;
    return result ?? WantedList(title: list.title, songs: [for (final s in songs3) WantedSong(track: s)], leftOut: 1);
  }

  @override
  Future<void> forget() async {
    signedIn = false;
    forgotten = true;
  }

  @override
  void close() {}
}

final songs3 = songs.sublist(0, 3);

void main() {
  setUpAll(loadFonts);

  String title(Rig r) => r.app.nav.top.title.value;
  WheelListState list(WidgetTester t) => t.stateList<WheelListState>(find.byType(WheelList)).last;
  List<WheelRow> rows(WidgetTester t) => list(t).widget.rows;
  List<String> labels(WidgetTester t) => [for (final r in rows(t)) r.label];
  WheelRow row(WidgetTester t, String label) => rows(t).firstWhere((r) => r.label == label);

  Future<void> choose(WidgetTester t, Rig r, String label) async {
    final at = labels(t).indexOf(label);
    expect(at, isNot(-1), reason: '$label in ${labels(t)}');
    r.app.input.step(at - list(t).selected);
    await t.pump();
    r.app.input.select();
    await settle(t);
  }

  Future<void> open(WidgetTester t, Rig r) async {
    unawaited(r.app.nav.push<void>('Mixtapes', (_) => const MixtapesScreen()));
    await settle(t);
    await choose(t, r, 'Bring in a playlist');
  }

  /// Until all songs have been looked for.
  Future<void> wait(WidgetTester t) async {
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  }

  /// Finds a song by its title; 'Low' only as another version, and nothing for 'Gone'.
  void answers(Rig r) => r.music.onSearch = (q) async => [
        if (q.contains('Low')) song(50, 'Low tide (Live)', 'Sable Coast', 412)
        else if (!q.contains('Gone'))
          for (final s in songs) if (q.contains(s.title)) s,
      ];

  testWidgets('without keys no account is offered, only links, files and text', (t) async {
    final r = Rig();
    await show(t, r);
    await open(t, r);
    expect(labels(t), ['YouTube link', 'From a file', 'Type or paste songs', 'How to get a file']);
    await choose(t, r, 'How to get a file');
    expect(find.textContaining('takeout.google.com'), findsOneWidget);
    r.app.input.menu();
    await settle(t);
    expect(title(r), 'Bring in');
  });

  testWidgets('typed songs are looked for, checked, and become a mixtape', (t) async {
    final r = Rig();
    answers(r);
    await show(t, r);
    await open(t, r);
    await choose(t, r, 'Type or paste songs');
    await t.enterText(find.byType(EditableText).last,
        'Marlo Finch - Last bus home\nSable Coast - Low tide\nNobody - Gone\nOona Vale - Paper kites');
    await choose(t, r, 'Find them');
    expect(title(r), 'Bringing in');
    expect(labels(t), contains('Stop for now'));
    await wait(t);
    expect(find.text('3 of 4 songs found.'), findsOneWidget);
    expect((row(t, 'Please check').detail, row(t, 'Not found').detail, row(t, 'Found').detail), ('1', '1', '2'));

    await choose(t, r, 'Please check');
    expect(row(t, 'Low tide').sub, 'Found: Low tide (Live)');
    await choose(t, r, 'Low tide');
    await choose(t, r, 'Low tide (Live)');
    expect(find.text('There is nothing left to look at here.'), findsOneWidget);
    r.app.input.menu();
    await settle(t);

    await choose(t, r, 'Not found');
    await choose(t, r, 'Gone');
    r.music.onSearch = null;
    await choose(t, r, 'Search myself');
    await choose(t, r, 'Search');
    await settle(t);
    await choose(t, r, 'Kaldt vann');
    r.app.input.menu();
    await settle(t);

    await choose(t, r, 'Save as a mixtape');
    await choose(t, r, 'Save mixtape');
    await settle(t);
    final m = r.library.mixtapes.single;
    expect((m.title, title(r)), ('My songs', 'My songs'));
    expect([for (final s in m.songs) s.title], ['Last bus home', 'Low tide (Live)', 'Kaldt vann', 'Paper kites']);
    expect(r.app.bringing.value, isNull);
    r.app.input.menu();
    await settle(t);
    expect(title(r), 'Bring in');
  });

  testWidgets('a file with several playlists: one at a time, and the search goes on elsewhere', (t) async {
    final r = Rig();
    answers(r);
    r.system.lists = [
      WantedList(title: 'Road trip', songs: [for (final s in songs3) WantedSong(title: s.title, artist: s.artist)]),
      WantedList(title: 'Rain', songs: [WantedSong(title: songs[3].title, artist: songs[3].artist)]),
    ];
    await show(t, r);
    await open(t, r);
    await choose(t, r, 'From a file');
    expect(labels(t), ['Road trip', 'Rain']);
    await choose(t, r, 'Road trip');
    r.app.input.menu();
    await settle(t);
    await choose(t, r, 'Rain');
    expect(r.app.nav.notice.value, 'Finish Road trip first: save it or drop it.');
    expect(title(r), 'Bringing in');
    r.app.nav.home();
    await wait(t);
    expect(r.app.bringing.value!.finished, isTrue);
    await open(t, r);
    await choose(t, r, 'Go on with Road trip');
    // One press is not enough to lose it, and the first row keeps it.
    await choose(t, r, 'Drop this playlist');
    expect(list(t).selected, 0);
    await choose(t, r, 'Keep it');
    expect(r.app.bringing.value, isNotNull);
    await choose(t, r, 'Drop this playlist');
    await choose(t, r, 'Drop the playlist');
    expect(title(r), 'Bring in');
    expect(r.app.bringing.value, isNull);
    expect(r.library.mixtapes, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('cancelling and a wrong file', (t) async {
    final r = Rig();
    await show(t, r);
    await open(t, r);
    await choose(t, r, 'From a file');
    expect(title(r), 'Bring in');
    r.system.listFailure = const AppFailure(FailureKind.badLink, 'There are no playlists in that file.');
    await choose(t, r, 'From a file');
    expect(r.app.nav.notice.value, 'There are no playlists in that file.');
    r.app.nav.hush();
  });

  testWidgets('trouble stops it, says why, and it goes on from there', (t) async {
    final r = Rig();
    r.music.failure = const AppFailure(FailureKind.offline, 'YouTube could not be reached.');
    await show(t, r);
    await open(t, r);
    bringIn(r.app, WantedList(title: 'Road trip', songs: [for (final s in songs3) WantedSong(title: s.title, artist: s.artist)]));
    await settle(t);
    expect(find.textContaining('YouTube could not be reached.'), findsOneWidget);
    expect(labels(t), ['Go on', 'Drop this playlist']);
    r.music.failure = null;
    await choose(t, r, 'Go on');
    await wait(t);
    expect(labels(t).first, 'Save as a mixtape');
  });

  testWidgets('an account: the code, the playlists, and a mixtape without any search', (t) async {
    final a = FakeAccount(), r = Rig(accounts: [a]);
    r.music.failure = const AppFailure(FailureKind.offline, 'Nothing is to be searched.');
    await show(t, r);
    await open(t, r);
    await choose(t, r, 'Your YouTube playlists');
    await choose(t, r, 'Sign in');
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.textContaining('google.com/device'), findsOneWidget);
    await choose(t, r, 'Copy it and open the page');
    expect((r.system.clipboard, r.system.opened.single.host), ('ABCD-EFGH', 'www.google.com'));
    a.asked!.complete(true);
    await settle(t);
    expect(labels(t), ['Liked on YouTube', 'Road trip', 'Sign out']);
    await choose(t, r, 'Road trip');
    expect(find.text('3 of 3 songs found. 1 more could not be brought in.'), findsOneWidget);
    await choose(t, r, 'Save as a mixtape');
    await choose(t, r, 'Save mixtape');
    expect(r.library.mixtapes.single.songs, songs3);
    // The sign-in lasts while the app is open.
    r.app.input.menu();
    await settle(t);
    expect(labels(t), contains('Road trip'));
    await choose(t, r, 'Sign out');
    expect(a.forgotten, isTrue);
    expect(labels(t), ['Sign in']);
  });

  testWidgets('a playlist from last time waits, and goes on when told to', (t) async {
    final first = Rig();
    first.music.failure = const AppFailure(FailureKind.rateLimited, 'Enough for now.');
    await show(t, first);
    bringIn(first.app, WantedList(title: 'Road trip', songs: [for (final s in songs3) WantedSong(title: s.title, artist: s.artist)]));
    await settle(t);
    final kept = first.library.bringing;
    expect(kept, isNotNull);
    await t.pumpWidget(const SizedBox());

    final r = Rig();
    r.library.bringing = kept;
    await show(t, r);
    await open(t, r);
    expect(r.app.bringing.value!.working, isFalse);
    await choose(t, r, 'Go on with Road trip');
    await choose(t, r, 'Go on');
    await wait(t);
    await choose(t, r, 'Drop this playlist');
    await choose(t, r, 'Drop the playlist');
    expect(r.library.bringing, isNull);
  });

  final three = WantedList(title: 'Road trip', songs: [for (final s in songs3) WantedSong(title: s.title, artist: s.artist)]);

  testWidgets('signing in makes the search faster, also with another page on top', (t) async {
    for (final elsewhere in [false, true]) {
      final a = FakeSearch(), r = Rig(accounts: [a]);
      r.music.failure = const AppFailure(FailureKind.needsVerification, 'YouTube wants a check.');
      await show(t, r);
      await open(t, r);
      bringIn(r.app, three);
      await settle(t);
      await choose(t, r, 'Go faster');
      await choose(t, r, 'Sign in');
      if (elsewhere) r.app.openSearch();
      await settle(t);
      a.asked!.complete(true);
      await wait(t);
      expect((a.looks, r.app.bringing.value!.finished), (3, true));
      expect(title(r), elsewhere ? 'Search' : 'Bringing in');
      if (elsewhere) {
        r.app.input.menu();
        await settle(t);
        expect(find.text('Signed in'), findsOneWidget);
        r.app.input.menu();
        await settle(t);
        expect(title(r), 'Bringing in');
      }
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('saving early says what is given up', (t) async {
    final r = Rig();
    answers(r);
    await show(t, r);
    await open(t, r);
    bringIn(r.app, three);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    await choose(t, r, 'Save what is found');
    expect(find.textContaining('2 songs of Road trip would not be looked for any more.'), findsOneWidget);
    await choose(t, r, 'Go on looking');
    expect(r.app.bringing.value!.working, isTrue);
    expect(r.library.bringing, isNotNull);
    await choose(t, r, 'Save what is found');
    await choose(t, r, 'Save what is found');
    await choose(t, r, 'Make mixtape');
    await settle(t);
    expect(r.library.mixtapes.single.songs, hasLength(1));
    expect(r.library.bringing, isNull);
  });

  testWidgets('what was found is shown again, and what was left out can come back', (t) async {
    final r = Rig();
    await show(t, r);
    await open(t, r);
    bringIn(r.app, WantedList(title: 'Known', songs: [for (final s in songs3) WantedSong(title: s.title, artist: s.artist, track: s)]));
    await settle(t);
    await choose(t, r, 'Found');
    await choose(t, r, songs3[2].title);
    expect(labels(t).first, songs3[2].title);
    await choose(t, r, 'Leave it out');
    r.app.input.menu();
    await settle(t);
    expect(row(t, 'Save as a mixtape').detail, '2');
    await choose(t, r, 'Left out');
    await choose(t, r, songs3[2].title);
    await choose(t, r, songs3[2].title);
    r.app.input.menu();
    await settle(t);
    expect(row(t, 'Save as a mixtape').detail, '3');
  });

  testWidgets('something else that was kept is forgotten', (t) async {
    final r = Rig();
    r.library.bringing = {'songs': 'none'};
    await show(t, r);
    expect((r.app.bringing.value, r.library.bringing), (null, null));
  });

  testWidgets('leaving or cancelling ends the sign-in, and errors can be tried again', (t) async {
    final a = FakeAccount(code: null, service: 'Spotify'), r = Rig(accounts: [a]);
    await show(t, r);
    await open(t, r);
    await choose(t, r, 'Your Spotify playlists');
    await choose(t, r, 'Sign in');
    expect(find.text('Go on in the browser'), findsOneWidget);
    await choose(t, r, 'Cancel');
    expect(labels(t), ['Sign in']);
    await choose(t, r, 'Sign in');
    r.app.input.menu();
    await settle(t);
    expect(a.asked!.isCompleted, isTrue);
    await choose(t, r, 'Your Spotify playlists');
    a.failure = const AppFailure(FailureKind.rateLimited, 'Enough for today.');
    await choose(t, r, 'Sign in');
    a.asked!.complete(true);
    await settle(t);
    expect(find.text('Enough for today.'), findsOneWidget);
    a.failure = null;
    await choose(t, r, 'Try again');
    expect(labels(t), contains('Road trip'));
    r.app.nav.hush();
  });

  final half = WantedList(title: 'Late summer, the long way round', leftOut: 2, songs: [
    for (final s in songs) WantedSong(title: s.title, artist: s.artist, duration: s.duration),
    const WantedSong(title: 'Gone', artist: 'Nobody'),
  ]);
  final pages = <String, Future<void> Function(WidgetTester, Rig)>{
    'bring': (t, r) async => open(t, r),
    'bring_help': (t, r) async => unawaited(r.app.nav.push<void>('Getting a file', (_) => const FileHelpScreen())),
    'bring_account': (t, r) async =>
        unawaited(r.app.nav.push<void>('YouTube', (_) => AccountListsScreen(account: r.app.accounts.first))),
    'bring_code': (t, r) async {
      unawaited(r.app.nav.push<void>('YouTube', (_) => AccountListsScreen(account: r.app.accounts.first)));
      await settle(t);
      await choose(t, r, 'Sign in');
    },
    'bring_lists': (t, r) async {
      (r.app.accounts.first as FakeAccount).signedIn = true;
      unawaited(r.app.nav.push<void>('YouTube', (_) => AccountListsScreen(account: r.app.accounts.first)));
    },
    'bring_going': (t, r) async {
      bringIn(r.app, half);
      for (var i = 0; i < 52; i++) {
        await t.pump(const Duration(seconds: 1));
      }
    },
    'bring_done': (t, r) async {
      bringIn(r.app, half);
      await wait(t);
    },
    'bring_choose': (t, r) async {
      bringIn(r.app, half);
      await wait(t);
      await choose(t, r, 'Please check');
      await choose(t, r, 'Low tide');
    },
  };
  for (final (name, size, dpr) in const [('', Size(420, 800), 2.0), ('_small', Size(261, 408), 1.0), ('_stereo', Size(1280, 720), 1.0)]) {
    for (final e in pages.entries) {
      testWidgets('picture of ${e.key}$name', (t) async {
        final r = Rig(accounts: [FakeAccount(), FakeAccount(service: 'Spotify', code: null)])..fill();
        answers(r);
        await show(t, r, size: size, dpr: dpr, still: true);
        await e.value(t, r);
        await settle(t);
        await shoot(t, '${e.key}$name');
        expect(t.takeException(), isNull);
        r.app.bring(null);
        await t.pump(const Duration(seconds: 1));
      });
    }
  }
}
