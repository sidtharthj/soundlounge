import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/core/models.dart';

import 'fakes.dart';

void main() {
  /// How many of these songs, given by their seconds, go on each side.
  (int, int) split(List<int> seconds) {
    final songs = [for (final (i, s) in seconds.indexed) track('youtube:$i', seconds: s)];
    final (:a, :b) = Mixtape.halves(songs);
    expect([...a, ...b], songs, reason: 'all of them, in order');
    return (a.length, b.length);
  }

  test('no song and one song', () {
    expect(split([]), (0, 0));
    expect(split([100]), (1, 0));
    expect(split([0]), (1, 0));
  });

  test('both sides play about equally long', () {
    expect(split([100, 100]), (1, 1));
    expect(split([100, 100, 100, 100]), (2, 2));
    expect(split([300, 100, 100, 100]), (1, 3));
    expect(split([100, 100, 100, 300]), (3, 1));
    expect(split([10, 20, 30, 40, 50, 60]), (4, 2));
  });

  test('one huge song first, last or in the middle leaves no side empty', () {
    expect(split([36000, 100, 100, 100]), (1, 3));
    expect(split([100, 100, 100, 36000]), (3, 1));
    expect(split([1, 36000]), (1, 1));
    final (a, b) = split([100, 36000, 100]);
    expect(a + b, 3);
    expect([a, b], isNot(contains(0)));
  });

  test('songs of unknown length count like the others', () {
    expect(split([0, 0, 0, 0]), (2, 2));
    expect(split([0, 0, 200, 200]), (2, 2));
    expect(split([200, 0, 0, 0, 0, 200]), (3, 3));
  });

  test('a song that is in there twice is kept once, at its first place', () {
    final songs = [for (final i in [1, 2, 1, 3, 2, 4, 1]) track('youtube:$i')];
    final (:a, :b) = Mixtape.halves(songs);
    expect((a.map((t) => t.nativeId).join(), b.map((t) => t.nativeId).join()), ('12', '34'));
    expect(Mixtape.halves([songs.first, songs.first]).b, isEmpty);
  });

  test('the sides cannot be changed', () {
    final (:a, :b) = Mixtape.halves([track('youtube:1'), track('youtube:2')]);
    expect(a.clear, throwsUnsupportedError);
    expect(b.clear, throwsUnsupportedError);
  });
}
