/// Mixtapes as the playlists of this app: making, filling, playing, sorting, keeping other lists, and deleting.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/core/contracts.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/device/skin.dart';
import 'package:phonl/device/wheel_list.dart';
import 'package:phonl/screens/app.dart';
import 'package:phonl/screens/files.dart';
import 'package:phonl/screens/mixtapes.dart';
import 'package:phonl/screens/queue.dart';
import 'package:phonl/screens/tracks.dart';

import 'fakes.dart';
import 'support.dart';

void main() {
  setUpAll(loadFonts);

  String title(Rig r) => r.app.nav.top.title.value;
  WheelListState list(WidgetTester t) => t.stateList<WheelListState>(find.byType(WheelList)).last;
  List<WheelRow> rows(WidgetTester t) => list(t).widget.rows;
  List<String> labels(WidgetTester t) => [for (final r in rows(t)) r.label];
  WheelRow row(WidgetTester t, String label) => rows(t).firstWhere((r) => r.label == label);

  /// Chooses a row with the wheel and the centre button, wherever it is on the page.
  Future<void> choose(WidgetTester t, Rig r, String label, {bool hold = false}) async {
    final at = labels(t).indexOf(label);
    expect(at, isNot(-1), reason: '$label in ${labels(t)}');
    r.app.input.step(at - list(t).selected);
    await t.pump();
    expect(list(t).selected, at);
    hold ? r.app.input.hold() : r.app.input.select();
    await settle(t);
  }

  Future<void> back(WidgetTester t, Rig r) async {
    r.app.input.menu();
    await settle(t);
  }

  Future<void> open(WidgetTester t, Rig r, String title, Widget page) async {
    unawaited(r.app.nav.push<void>(title, (_) => page));
    await settle(t);
  }

  Future<void> openMixtape(WidgetTester t, Rig r, String id) async {
    openTape(r.app, id);
    await settle(t);
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(find.byType(EditableText).last, text);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    await settle(t);
  }

  String typed(WidgetTester t) => t.widget<EditableText>(find.byType(EditableText).last).controller.text;

  /// Until the tape is in the deck and plays.
  Future<void> tapeIn(WidgetTester t) async {
    for (var i = 0; i < 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('make one from home with a name only, change its name, color and note, and delete it', (t) async {
    final r = Rig();
    await show(t, r);
    expect(labels(t).indexOf('Mixtapes'), labels(t).indexOf('Search') + 1);
    expect(row(t, 'Mixtapes').detail, 'Your playlists');
    await choose(t, r, 'Mixtapes');
    expect(find.textContaining('A mixtape is a playlist with two sides'), findsOneWidget);
    await choose(t, r, 'New mixtape');
    await type(t, 'Road trip');
    expect(title(r), 'Road trip');
    expect(find.text('Ready for songs'), findsOneWidget);
    expect(labels(t), ['Add songs', 'Edit mixtape', 'Delete mixtape']);

    await choose(t, r, 'Edit mixtape');
    await choose(t, r, 'Name');
    expect(typed(t), 'Road trip');
    await type(t, 'Long road trip');
    await choose(t, r, 'Color');
    await choose(t, r, 'Note');
    await type(t, 'For the tunnel.');
    final m = r.library.mixtapes.single;
    expect((m.title, m.labelColor, m.note), ('Long road trip', 1, 'For the tunnel.'));
    expect(title(r), 'Edit mixtape', reason: 'only the user goes back');
    await back(t, r);
    expect(title(r), 'Long road trip');
    expect(find.text('For the tunnel.'), findsOneWidget);

    await choose(t, r, 'Delete mixtape');
    expect(find.text('Delete Long road trip?'), findsOneWidget);
    await choose(t, r, 'Keep the mixtape');
    expect(r.library.mixtapes, hasLength(1));
    await choose(t, r, 'Delete mixtape');
    await choose(t, r, 'Delete the mixtape');
    expect(r.library.mixtapes, isEmpty);
    expect(title(r), 'Mixtapes');
    await back(t, r);
    expect(title(r), 'Home');
  });

  testWidgets('home and the list of mixtapes say how much there is', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    expect(row(t, 'Mixtapes').detail, '3');
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 0, status: PlayerStatus.playing, label: sideLabel(m, TapeSide.a));
    await choose(t, r, 'Mixtapes');
    final first = row(t, m.title);
    expect((first.sub, first.playing), ('6 songs, 25 min', true), reason: 'the size stays when it is in the deck');
    expect(row(t, 'Kitchen, late').playing, isFalse);
  });

  test('new mixtapes get colors of their own', () {
    var all = <Mixtape>[];
    for (var i = 0; i < tapeLabels.length * 2; i++) {
      all = [Mixtape(id: '$i', title: '$i', createdAt: DateTime(2026), labelColor: freshLabel(all)), ...all];
    }
    for (var c = 0; c < tapeLabels.length; c++) {
      expect(all.where((m) => m.labelColor == c), hasLength(2));
    }
    expect(all.take(tapeLabels.length).map((m) => m.labelColor).toSet(), hasLength(tapeLabels.length));
  });

  testWidgets('a song goes on a mixtape with one press, once, or on a new one', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await open(t, r, 'Liked songs', const LikedScreen());
    await choose(t, r, songs[3].title, hold: true);
    await choose(t, r, 'Add to a mixtape');
    expect([for (final x in rows(t)) (x.label, x.glyph?.name)],
        [('New mixtape', 'plus'), ('Rainy bus rides', 'check'), ('Kitchen, late', null), ('Long drive north', null)]);
    expect(row(t, 'Kitchen, late').sub, '1 song, 5 min');
    await choose(t, r, 'Rainy bus rides');
    expect(r.app.nav.notice.value, 'It is already on side A of Rainy bus rides.');
    await choose(t, r, 'Kitchen, late');
    expect(r.library.mixtape('b')!.sideA, [songs[5], songs[3]]);
    expect((title(r), r.app.nav.notice.value), ('Add to a mixtape', 'Added to side A of Kitchen, late.'));
    expect(row(t, 'Kitchen, late').glyph?.name, 'check');
    await choose(t, r, 'New mixtape');
    expect(typed(t), '');
    await type(t, 'Kites');
    final made = r.library.mixtapes.first;
    expect((made.title, made.songs.single), ('Kites', songs[3]));
    expect(r.library.mixtapes.skip(1).map((m) => m.labelColor), isNot(contains(made.labelColor)));
    expect((title(r), r.app.nav.notice.value), ('Add to a mixtape', 'Added to side A of Kites.'));
  });

  testWidgets('songs go to the end, and holding a mixtape gives the choice of a side', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await open(t, r, 'Add to a mixtape', PickTape(track: songs[2]));
    await choose(t, r, 'Rainy bus rides');
    expect(r.library.mixtape('a')!.sideB, [songs[9], songs[7], songs[2]]);
    expect(r.app.nav.notice.value, 'Added to side B of Rainy bus rides.');
    await choose(t, r, 'Rainy bus rides', hold: true);
    expect(title(r), 'Which side?');
    expect((row(t, 'Side A').glyph, row(t, 'Side B').glyph?.name), (null, 'check'));
    await choose(t, r, 'Side A');
    expect(r.library.mixtape('a')!.sideA.last, songs[2], reason: 'on both sides, as asked');
    await choose(t, r, 'Side B');
    expect(r.library.mixtape('a')!.sideB, hasLength(3));
  });

  testWidgets('the first mixtape of all is explained where a song is added', (t) async {
    final r = Rig();
    await show(t, r);
    await open(t, r, 'Add to a mixtape', PickTape(track: songs[2]));
    expect(find.text('No mixtapes yet'), findsOneWidget);
    expect(find.textContaining('A mixtape is a playlist with two sides'), findsOneWidget);
    await choose(t, r, 'New mixtape');
    await type(t, 'Kites');
    expect(r.library.mixtapes.single.sideA, [songs[2]]);
  });

  testWidgets('both sides are one list; play, shuffle, a side and a single song', (t) async {
    final r = Rig()..fill();
    final m = r.library.mixtapes.first;
    await show(t, r);
    await openMixtape(t, r, 'a');
    expect(labels(t), [
      'Play', 'Shuffle', //
      'Side A', for (final s in m.sideA) s.title,
      'Side B', for (final s in m.sideB) s.title,
      'Add songs', 'Edit mixtape', 'Copy mixtape code', 'Delete mixtape',
    ]);
    expect((row(t, 'Side A').sub, row(t, 'Side A').detail), ('4 songs, 15 min', 'Play'));
    await choose(t, r, 'Play');
    await tapeIn(t);
    var s = r.player.state.value;
    expect(s.queue, m.sideA);
    expect((s.index, s.shuffle, s.sourceLabel, r.app.nav.top.name), (0, false, sideLabel(m, TapeSide.a), 'now'));
    await back(t, r);
    expect(r.app.nav.top.name, isNull);
    await choose(t, r, m.sideB[1].title);
    await tapeIn(t);
    s = r.player.state.value;
    expect((s.current, s.sourceLabel), (m.sideB[1], sideLabel(m, TapeSide.b)));
    await back(t, r);
    expect(row(t, m.sideB[1].title).playing, isTrue);
    await choose(t, r, 'Shuffle');
    await tapeIn(t);
    expect((r.app.nav.top.name, r.player.state.value.shuffle), ('now', true));
    expect(m.sideB, contains(r.player.state.value.current), reason: 'the side that is up');
  });

  testWidgets('with side A blank it plays side B, and pressing a blank side fills it', (t) async {
    final r = Rig()..fill();
    r.library.mixtapes = [Mixtape(id: 'x', title: 'Only B', createdAt: DateTime(2026), sideB: songs.sublist(0, 2))];
    await show(t, r);
    await openMixtape(t, r, 'x');
    expect((row(t, 'Side A').sub, row(t, 'Side A').detail), ('Blank', 'Add songs'));
    await choose(t, r, 'Play');
    await tapeIn(t);
    expect(r.player.state.value.queue, songs.sublist(0, 2));
    await back(t, r);
    await choose(t, r, 'Side A');
    expect((title(r), row(t, 'Put them on').detail), ('Add songs', 'Side A'));
  });

  testWidgets('in the deck the headings of the sides rewind it and swap it', (t) async {
    final r = Rig()..fill();
    final m = r.library.mixtapes.first;
    r.player.put(queue: m.sideA, index: 2, status: PlayerStatus.playing, label: sideLabel(m, TapeSide.a));
    await show(t, r);
    await openMixtape(t, r, 'a');
    expect((row(t, 'Side A').detail, row(t, 'Side B').detail), ('Rewind', 'Swap'));
    expect(find.text('Side A, song 3 of 4'), findsOneWidget);
    await choose(t, r, 'Side A');
    await tapeIn(t);
    expect((r.player.state.value.index, title(r)), (0, m.title));
    await choose(t, r, 'Side B');
    await tapeIn(t);
    expect(r.player.state.value.queue, m.sideB);
    expect((row(t, 'Side A').detail, row(t, 'Side B').detail), ('Swap', 'Rewind'));
  });

  testWidgets('add songs from the page, which marks what is on it already', (t) async {
    final r = Rig()..fill();
    r.library.liked = [song(50, 'Long one', 'A', 5000), song(51, 'Short one', 'B', 200), song(52, 'Not played yet', 'C', 0, source: 'file')];
    await show(t, r);
    await openMixtape(t, r, 'b');
    await choose(t, r, 'Add songs');
    await choose(t, r, 'Liked songs');
    for (final s in r.library.liked) {
      await choose(t, r, s.title);
      expect(r.app.nav.notice.value, 'Added to side A of Kitchen, late.');
      expect(row(t, s.title).glyph?.name, 'check');
    }
    await choose(t, r, 'Short one');
    expect(r.app.nav.notice.value, 'It is already on side A of Kitchen, late.');
    expect(r.library.mixtape('b')!.sideA, [songs[5], ...r.library.liked]);
    await back(t, r);
    await choose(t, r, 'Put them on');
    await choose(t, r, 'Recent');
    await choose(t, r, songs[0].title);
    expect(r.library.mixtape('b')!.sideB, [songs[0]]);
  });

  testWidgets('a picked up song goes across the sides, and MENU puts it back', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await openMixtape(t, r, 'a');
    Mixtape now() => r.library.mixtape('a')!;
    await choose(t, r, songs[8].title, hold: true);
    await choose(t, r, 'Move');
    expect(r.app.nav.notice.value, 'Turn to move the song. Press to drop it.');
    r.app.input.step(2);
    await t.pump();
    await shoot(t, 'tape_move');
    expect(labels(t).sublist(6), ['Side B', songs[9].title, songs[8].title, songs[7].title]);
    expect(list(t).selected, 8);
    expect(row(t, 'Side B').sub, '3 songs, 14 min');
    await back(t, r);
    expect((title(r), now().sideA.last, list(t).selected), ('Rainy bus rides', songs[8], 6));

    await choose(t, r, songs[8].title, hold: true);
    await choose(t, r, 'Move');
    r.app.input.step(1);
    r.app.input.select();
    await settle(t);
    expect(now().sideA, [songs[0], songs[3], songs[4]]);
    expect(now().sideB, [songs[8], songs[9], songs[7]]);
    // As far up as it goes: the first song of side A.
    await choose(t, r, songs[8].title, hold: true);
    await choose(t, r, 'Move');
    r.app.input.step(-20);
    r.app.input.select();
    await settle(t);
    expect(now().sideA, [songs[8], songs[0], songs[3], songs[4]]);
  });

  testWidgets('what another device does to a mixtape stays, when a song is dropped after it', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await openMixtape(t, r, 'a');
    Mixtape now() => r.library.mixtape('a')!;
    await choose(t, r, songs[0].title, hold: true);
    await choose(t, r, 'Move');
    r.app.input.step(2);
    await t.pump();
    // Side A was 0, 3, 4, 8. One is taken off and one put on by somebody else.
    await r.library.saveMixtape(now().copyWith(sideA: [songs[0], songs[3], songs[8], songs[2]]));
    await settle(t);
    r.app.input.select();
    await settle(t);
    expect(now().sideA, [songs[3], songs[0], songs[8], songs[2]]);

    // The song itself is gone meanwhile, so it stays gone.
    await choose(t, r, songs[8].title, hold: true);
    await choose(t, r, 'Move');
    r.app.input.step(-1);
    await t.pump();
    await r.library.saveMixtape(now().copyWith(sideA: [songs[3], songs[0], songs[2]]));
    r.app.input.select();
    await settle(t);
    expect(now().sideA, [songs[3], songs[0], songs[2]]);
  });

  testWidgets('a song that is on both sides stays on its own', (t) async {
    final r = Rig()..fill();
    r.library.mixtapes = [
      Mixtape(id: 'x', title: 'Twice', createdAt: DateTime(2026), sideA: [songs[0], songs[3]], sideB: [songs[4], songs[0]]),
    ];
    await show(t, r);
    await openMixtape(t, r, 'x');
    await choose(t, r, songs[0].title, hold: true);
    expect(labels(t), isNot(contains('Move to side B')));
    await choose(t, r, 'Move');
    r.app.input.step(9);
    await t.pump();
    expect(r.app.nav.notice.value, contains('on side B as well'));
    r.app.input.select();
    await settle(t);
    expect(r.library.mixtape('x')!.sideA, [songs[3], songs[0]]);
    expect(r.library.mixtape('x')!.sideB, [songs[4], songs[0]]);
  });

  testWidgets('songs go to the other side and come off', (t) async {
    final r = Rig()..fill();
    await show(t, r);
    await openMixtape(t, r, 'a');
    Mixtape now() => r.library.mixtape('a')!;
    await choose(t, r, songs[3].title, hold: true);
    await choose(t, r, 'Move to side B');
    expect(now().sideA, [songs[0], songs[4], songs[8]]);
    expect(now().sideB, [songs[9], songs[7], songs[3]]);
    expect((title(r), r.app.nav.notice.value), ('Rainy bus rides', 'Now on side B.'));
    await choose(t, r, songs[3].title, hold: true);
    await choose(t, r, 'Take off this mixtape');
    expect(now().songs, isNot(contains(songs[3])));
    expect((title(r), r.app.nav.notice.value), ('Rainy bus rides', 'Taken off Rainy bus rides.'));
    expect(labels(t), isNot(contains(songs[3].title)));
  });

  testWidgets('a mixtape that is all on one side can be evened out', (t) async {
    final r = Rig()..fill();
    r.library.mixtapes = [Mixtape(id: 'x', title: 'One side', createdAt: DateTime(2026), sideA: songs)];
    await show(t, r);
    await openMixtape(t, r, 'x');
    await choose(t, r, 'Even out the sides');
    final m = r.library.mixtape('x')!;
    expect(m.songs, songs, reason: 'in the same order');
    expect((m.sideA.length - m.sideB.length).abs(), lessThan(3));
    expect(labels(t), isNot(contains('Even out the sides')));
  });

  testWidgets('the queue can be kept as a mixtape', (t) async {
    final r = Rig()..fill();
    r.player.put(queue: [songs[2], songs[0], songs[2]], index: 1, status: PlayerStatus.playing, label: 'Kitchen, late, side A');
    await show(t, r);
    await open(t, r, 'Queue', const QueueScreen());
    expect(rows(t)[list(t).selected].label, songs[0].title, reason: 'starts at the song that plays');
    await choose(t, r, 'Save as a mixtape');
    expect(typed(t), 'Kitchen, late');
    await type(t, 'Tonight');
    final m = r.library.mixtapes.first;
    expect((m.title, m.sideA.single, m.sideB.single), ('Tonight', songs[2], songs[0]));
    expect((title(r), r.app.nav.notice.value), ('Queue', 'Saved. It is under Mixtapes.'));
  });

  testWidgets('a YouTube playlist can be kept as a mixtape', (t) async {
    final r = Rig();
    await show(t, r);
    r.app.openSearch();
    await settle(t);
    r.system.clipboard = 'https://www.youtube.com/playlist?list=x';
    await choose(t, r, 'Paste a link');
    expect(rows(t)[list(t).selected].label, songs[0].title);
    await choose(t, r, 'Save as a mixtape');
    expect(typed(t), 'A shared list');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(r.library.mixtapes.single.title, 'A shared list');
    expect(r.library.mixtapes.single.songs, songs);
  });

  testWidgets('a name that is too long is cut to what can be typed', (t) async {
    final r = Rig();
    await show(t, r);
    unawaited(saveAsMixtape(r.app, songs, 'Long ' * 30));
    await settle(t);
    expect(typed(t).length, 60);
  });

  testWidgets('a mixtape code makes a mixtape, and a wrong one says so', (t) async {
    final r = Rig();
    await show(t, r);
    await open(t, r, 'Mixtapes', const MixtapesScreen());
    await choose(t, r, 'Add from a code');
    await t.enterText(find.byType(EditableText).last, 'nonsense');
    await choose(t, r, 'Add mixtape');
    expect(find.text('That is not a mixtape code.'), findsOneWidget);
    await t.enterText(find.byType(EditableText).last, 'code:From Mina');
    await choose(t, r, 'Add mixtape');
    await settle(t);
    expect((title(r), r.app.nav.notice.value), ('From Mina', 'From Mina is now one of your mixtapes.'));
  });

  testWidgets('hundreds of songs: only the rows in view are built, and the wheel gets to the end', (t) async {
    final r = Rig();
    final many = [for (var i = 0; i < 600; i++) song(1000 + i, 'Song $i', 'Someone', i.isEven ? 200 : 0)];
    final (:a, :b) = Mixtape.halves(many);
    r.library.mixtapes = [Mixtape(id: 'x', title: 'All of it', createdAt: DateTime(2026), sideA: a, sideB: b)];
    await show(t, r);
    await openMixtape(t, r, 'x');
    expect(find.textContaining('Song ').evaluate().length, lessThan(20));
    await choose(t, r, 'Song 599');
    await tapeIn(t);
    expect(r.player.state.value.current, many.last);
  });

  final pages = <String, Widget>{
    'mixtapes': const MixtapesScreen(),
    'mixtape': const TapeScreen(id: 'a'),
    'mixtape_empty': const TapeScreen(id: 'y'),
    'mixtape_gone': const TapeScreen(id: 'z'),
    'mixtape_edit': const TapeEditor(id: 'a'),
    'mixtape_pick': PickTape(track: songs[1]),
    'mixtape_side': PickSide(track: songs[1], tapeId: 'c'),
    'mixtape_add': const AddSongs(target: TapeTarget('a', TapeSide.b)),
    'mixtape_add_files': const FilesScreen(target: TapeTarget('a', TapeSide.b)),
  };
  for (final size in const [Size(261, 408), Size(360, 640), Size(915, 412), Size(1600, 1000)]) {
    testWidgets('nothing overflows at ${size.width.round()}x${size.height.round()}', (t) async {
      for (final e in pages.entries) {
        final r = Rig()..fill();
        r.library.mixtapes = [...r.library.mixtapes, Mixtape(id: 'y', title: 'Songs to learn', createdAt: DateTime(2026))];
        await show(t, r, size: size, text: 1.3);
        await open(t, r, 'Mixtapes', e.value);
        expect(t.takeException(), isNull, reason: e.key);
        await t.pumpWidget(const SizedBox());
      }
    });
  }
}
