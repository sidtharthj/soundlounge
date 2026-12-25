import '../core/models.dart';

const maxTapeTitle = 120;
const maxTapeNote = 1000;
const maxTracksPerSide = 200;

/// Why [t] cannot go on that side, as one sentence, or null when it can.
String? whyNotOnSide(Mixtape m, TapeSide side, Track t) {
  if (t.source == 'spotify') return 'Spotify songs cannot go on a tape. They stay in the Spotify section.';
  if (m.side(side).contains(t)) return '"${t.title}" is already on this side.';
  if (t.duration <= Duration.zero) {
    return 'The length of "${t.title}" is not known yet, so it cannot go on a tape. Play it once first.';
  }
  if (m.side(side).length >= maxTracksPerSide) return 'A side holds at most $maxTracksPerSide songs.';
  if (!m.fits(t, side)) return '"${t.title}" does not fit on the tape left on this side.';
  return null;
}

/// Why a whole tape breaks the rules, as one sentence, or null when it is fine.
String? whyNotATape(Mixtape m) {
  if (m.id.isEmpty) return 'This tape is damaged.';
  if (m.minutes != 60 && m.minutes != 90) return 'A tape is either 60 or 90 minutes long.';
  if (m.labelColor < 0) return 'That label colour does not exist.';
  if (m.title.length > maxTapeTitle) return 'A tape name can have at most $maxTapeTitle characters.';
  if (m.note.length > maxTapeNote) return 'A tape note can have at most $maxTapeNote characters.';
  for (final side in TapeSide.values) {
    var filled = m.copyWith(sideA: const [], sideB: const []);
    if (m.side(side).length > maxTracksPerSide) return 'A side holds at most $maxTracksPerSide songs.';
    for (final t in m.side(side)) {
      final reason = whyNotOnSide(filled, side, t);
      if (reason != null) return reason;
      final tracks = [...filled.side(side), t];
      filled = side == TapeSide.a ? filled.copyWith(sideA: tracks) : filled.copyWith(sideB: tracks);
    }
  }
  return null;
}
