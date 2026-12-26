import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/bring/match.dart';
import 'package:phonl/bring/wanted.dart';
import 'package:phonl/core/models.dart';

int _n = 0;
Track t(String title, String artist, int seconds) =>
    Track(id: 'youtube:${++_n}', title: title, artist: artist, duration: Duration(seconds: seconds));
WantedSong w(String title, [String artist = '', int seconds = 0]) =>
    WantedSong(title: title, artist: artist, duration: Duration(seconds: seconds));

void main() {
  test('the words for the search leave out what is only packaging', () {
    expect(searchWords(w('Last bus home (feat. Oona Vale) - Remastered 2011', 'Marlo Finch, Oona Vale, Dee')),
        'Marlo Finch Oona Vale Last bus home');
    expect(searchWords(w('Low tide [Official Video]')), 'Low tide');
    expect(searchWords(w('Paper kites - Live at the harbour', 'Oona Vale')), 'Oona Vale Paper kites - Live at the harbour');
    expect(searchWords(w('(feat. Nobody)')), '(feat. Nobody)');
    expect(searchWords(w('x' * 500, 'y')).length, 150);
  });

  test('the right length and version win over the order of the answers', () {
    final song = w('Last bus home', 'Marlo Finch', 222);
    final right = t('Marlo Finch - Last Bus Home (Official Audio)', 'Marlo Finch', 223);
    final m = bestMatch(song, [
      t('Last bus home (Live)', 'Marlo Finch', 224),
      t('Last bus home cover', 'Somebody', 222),
      t('Last bus home 1 hour loop', 'Loops', 3600),
      right,
    ]);
    expect(m.track, right);
    expect(m.sure, isTrue);
    expect(m.others.first, right);
    expect(m.others.length, 4);
  });

  test('a live version is right when it was asked for', () {
    final live = t('Last bus home (Live)', 'Marlo Finch', 260);
    final m = bestMatch(w('Last bus home - Live', 'Marlo Finch', 259), [t('Last bus home', 'Marlo Finch', 222), live]);
    expect(m.track, live);
    expect(m.sure, isTrue);
  });

  test('doubt is shown: another version, another length, or no artist', () {
    final song = w('Last bus home', 'Marlo Finch', 222);
    expect(bestMatch(song, [t('Last bus home (Remix)', 'Marlo Finch', 222)]).sure, isFalse);
    expect(bestMatch(song, [t('Last bus home', 'Marlo Finch', 290)]).sure, isFalse);
    expect(bestMatch(w('Last bus home'), [t('Last bus home', 'Marlo Finch', 222)]).sure, isFalse);
    expect(bestMatch(w('Last bus home'), [t('Last bus home', 'Marlo Finch', 222)]).track, isNotNull);
  });

  test('something else is not taken, but can still be chosen', () {
    final m = bestMatch(w('Last bus home', 'Marlo Finch', 222), [t('Cooking rice', 'Kitchen', 600)]);
    expect(m.track, isNull);
    expect(m.others.length, 1);
    expect(bestMatch(w('Home', 'Marlo Finch', 222), const []).track, isNull);
    // The same title by somebody else entirely, much longer.
    expect(bestMatch(w('Home', 'Marlo Finch', 222), [t('Home', 'Other', 1000)]).track, isNull);
  });

  test('accents, other scripts and other spellings', () {
    expect(bestMatch(w('Señorita café', 'Beyoncé'), [t('Beyonce - Senorita Cafe', 'BeyoncéVEVO', 200)]).sure, isTrue);
    expect(bestMatch(w("Don't stop", 'A & B'), [t('A and B - Dont Stop', 'x', 200)]).sure, isTrue);
    expect(bestMatch(w('夜の電車', '青い窓', 198), [t('青い窓「夜の電車」MV', '青い窓', 199)]).sure, isTrue);
    expect(bestMatch(w('Тихий двор', 'Лес и поле', 214), [t('Лес и поле - Тихий двор', 'Лес', 214)]).sure, isTrue);
    // Written in Latin letters on YouTube: the artist and the length speak for it, but someone should look.
    final other = bestMatch(w('夜の電車', 'Aoi Mado', 198), [t('Yoru no densha', 'Aoi Mado', 198)]);
    expect(other.track, isNotNull);
    expect(other.sure, isFalse);
  });
}
