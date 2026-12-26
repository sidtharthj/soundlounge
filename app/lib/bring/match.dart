/// Telling which of YouTube's answers is the song that was wanted.
library;

import 'dart:math' as math;

import '../core/models.dart';
import 'wanted.dart';

/// What was found for one song.
class Match {
  const Match({this.track, this.sure = false, this.others = const []});

  /// Null when nothing looked like the song.
  final Track? track;

  /// False when the user had better look at it.
  final bool sure;

  /// Everything there was to choose from, the likeliest first.
  final List<Track> others;
}

/// What to type into the search for [song].
String searchWords(WantedSong song) {
  final artists = _artists(song.artist).take(2).join(' ');
  final words = '$artists ${_plain(song.title)}'.trim();
  return words.length <= 150 ? words : words.substring(0, 150).trim();
}

/// Picks the likeliest of [found]. Being wrong is worse than asking, so [Match.sure] takes a fitting title, a fitting
/// artist and, where both are known, a fitting length.
Match bestMatch(WantedSong song, List<Track> found) {
  final rated = [for (final (i, t) in found.indexed) (track: t, rating: _rate(song, t), place: i)]
    ..sort((a, b) {
      final by = b.rating.points.compareTo(a.rating.points);
      return by != 0 ? by : a.place.compareTo(b.place);
    });
  final others = [for (final r in rated) r.track];
  final best = rated.where((r) => r.rating.possible).firstOrNull;
  return best == null
      ? Match(others: others)
      : Match(track: best.track, sure: best.rating.sure, others: [best.track, ...others.where((t) => t != best.track)]);
}

({double points, bool possible, bool sure}) _rate(WantedSong song, Track t) {
  final said = _Words('${t.title} ${t.artist}');
  final title = said.share(_words(_plain(song.title)));
  final artists = _artists(song.artist);
  final artist = artists.fold(0.0, (m, a) => math.max(m, said.share(_words(a))));
  final off = song.duration > Duration.zero && t.duration > Duration.zero
      ? (song.duration - t.duration).inSeconds.abs()
      : null;

  // Another version of the song: asked for but not offered, or offered but not asked for.
  final asked = _versions(song.title), offered = _versions(t.title);
  final other = offered.difference(asked).length, missing = asked.difference(offered).length;

  final time = switch (off) { null => 0.0, <= 3 => 0.5, <= 10 => 0.35, <= 30 => 0.1, <= 60 => -0.2, _ => -0.7 };
  final own = artists.any((a) => _words(t.artist).join().contains(_words(a).join())) && artist > 0 ? 0.15 : 0.0;
  return (
    points: title + 0.8 * artist + time + own - 0.5 * other - 0.3 * missing,
    possible: title >= 0.5 && (artists.isEmpty || artist > 0 || title == 1) && (off == null || off <= 240) ||
        // The title may be written in another script on YouTube.
        artist >= 0.6 && off != null && off <= 4,
    sure: title >= 0.75 && artists.isNotEmpty && artist >= 0.6 && (off == null || off <= 20) && other == 0 && missing == 0,
  );
}

const _marks = {
  'live': 'live', 'karaoke': 'karaoke', 'cover': 'cover', 'remix': 'remix', 'instrumental': 'instrumental',
  'acoustic': 'acoustic', 'slowed': 'slowed', 'reverb': 'slowed', 'nightcore': 'nightcore', 'sped': 'sped',
  '8d': '8d', 'reaction': 'reaction', 'tutorial': 'tutorial', 'lesson': 'tutorial', 'loop': 'loop', 'hour': 'loop',
  'hours': 'loop', 'teaser': 'teaser', 'trailer': 'teaser', 'mashup': 'mashup', 'demo': 'demo', 'bootleg': 'remix',
};

Set<String> _versions(String title) => {for (final w in _words(title)) ?_marks[w]};

/// Without what is only packaging: '(feat. Someone)', ' - Remastered 2011', '[Official Video]'.
String _plain(String title) {
  final bare = title
      .replaceAll(RegExp(r'[(\[](?:feat|ft|featuring|with|from)\b[^)\]]*[)\]]', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'[(\[][^)\]]*(?:official|lyrics?|audio|video|visuali[sz]er|remaster(?:ed)?|\bhd\b|\bhq\b)[^)\]]*[)\]]', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s[-\u2013]\s[^-\u2013]*\b(?:remaster(?:ed)?|mono|stereo|single version|album version)\b.*$', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return bare.isEmpty ? title : bare;
}

List<String> _artists(String artist) => [
      for (final a in artist.split(RegExp(r'\s*[,;]\s*|\s+(?:feat\.?|ft\.?|featuring)\s+', caseSensitive: false)))
        if (a.trim().isNotEmpty) a.trim(),
    ];

final _word = RegExp(r'[\p{L}\p{N}\p{M}]+', unicode: true);

List<String> _words(String s) => [
      for (final m in _word.allMatches(_fold(s.toLowerCase().replaceAll(RegExp("['\u2019`]"), '').replaceAll('&', ' and '))))
        m[0]!,
    ];

class _Words {
  _Words(String text) : _set = _words(text).toSet() {
    _all = _set.join();
  }
  final Set<String> _set;
  late final String _all;

  /// How much of [words] is in here. Scripts without spaces give one long word, which is looked for inside.
  double share(List<String> words) => words.isEmpty
      ? 0
      : words.where((w) => _set.contains(w) || w.codeUnitAt(0) > 0x2e80 && _all.contains(w)).length / words.length;
}

const _plainLetters = {
  'àáâãäåāăą': 'a', 'çćč': 'c', 'ďđ': 'd', 'èéêëēęě': 'e', 'ğ': 'g', 'ìíîïīı': 'i', 'ł': 'l', 'ñńň': 'n',
  'òóôõöøōő': 'o', 'ŕř': 'r', 'śšş': 's', 'ťţ': 't', 'ùúûüūůű': 'u', 'ýÿ': 'y', 'žźż': 'z', 'æ': 'ae', 'œ': 'oe', 'ß': 'ss',
};
final _folds = {
  for (final e in _plainLetters.entries)
    for (final c in e.key.split('')) c: e.value,
};

/// Accents are often left out, or written as marks of their own.
String _fold(String s) {
  final out = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x300 && r <= 0x36f) continue;
    final c = String.fromCharCode(r);
    out.write(_folds[c] ?? c);
  }
  return '$out';
}
