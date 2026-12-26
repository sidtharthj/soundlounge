import '../core/models.dart';

const maxTapeTitle = 120;
const maxTapeNote = 1000;

/// Why [t] cannot go on that side, as one sentence, or null when it can.
String? whyNotOnSide(Mixtape m, TapeSide side, Track t) =>
    m.side(side).contains(t) ? '"${t.title}" is already on this side.' : null;

/// Why a whole mixtape breaks the rules, as one sentence, or null when it is fine.
String? whyNotATape(Mixtape m) {
  if (m.id.isEmpty) return 'This mixtape is damaged.';
  if (m.labelColor < 0) return 'That label colour does not exist.';
  if (m.title.length > maxTapeTitle) return 'The name of a mixtape can have at most $maxTapeTitle characters.';
  if (m.note.length > maxTapeNote) return 'The note of a mixtape can have at most $maxTapeNote characters.';
  for (final side in TapeSide.values) {
    final seen = <Track>{};
    for (final t in m.side(side)) {
      if (!seen.add(t)) return '"${t.title}" is on this side twice.';
    }
  }
  return null;
}
