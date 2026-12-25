library;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import 'app.dart';
import 'playlists.dart';
import 'tracks.dart';

class QueueScreen extends StatelessWidget {
  const QueueScreen({super.key});

  static Future<void> _save(App app, PlayerSnapshot s) async {
    final id = await newPlaylist(app, tracks: s.queue, name: s.sourceLabel ?? '');
    if (id != null) app.nav.say('Saved. You find it under playlists.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context);
    return ListenableBuilder(
      listenable: app.player.state,
      builder: (_, _) {
        final s = app.player.state.value;
        if (s.queue.isEmpty) {
          return WheelList(
            header: const MessagePanel(
                glyph: Glyph.play, title: 'The queue is empty', text: 'Hold the centre button on a song to add it here.'),
            rows: [WheelRow('Search for music', chevron: true, onSelect: app.openSearch)],
          );
        }
        // Spotify's songs may not be kept in our own lists.
        final keep = s.queue.first.source != 'spotify';
        return WheelList(
          initial: s.index + (keep ? 1 : 0),
          header: s.sourceLabel == null
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
                  child: Text('From ${s.sourceLabel}', style: readingText(skin.soft), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
          rows: [
            if (keep) WheelRow('Save as playlist', glyph: Glyph.plus, chevron: true, onSelect: () => _save(app, s)),
            for (var i = 0; i < s.queue.length; i++)
              () {
                final row = trackRow(app, s.queue[i], onSelect: () => app.attempt(() => app.player.jumpTo(i)), extra: [
                  WheelRow('Remove from queue', onSelect: () {
                    app.nav.pop();
                    // The queue may have moved on while the options were open.
                    final now = app.player.state.value.queue;
                    final at = i < now.length && now[i] == s.queue[i] ? i : now.indexOf(s.queue[i]);
                    if (at >= 0) app.attempt(() => app.player.removeAt(at), done: 'Removed from the queue.');
                  }),
                ]);
                // The same song can be queued twice, so the marker follows the place, not the song.
                return WheelRow(row.label,
                    sub: row.sub, detail: row.detail, playing: i == s.index, onSelect: row.onSelect, onMore: row.onMore);
              }(),
          ],
        );
      },
    );
  }
}
