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
            header: MessagePanel(
                glyph: Glyph.play, title: 'The queue is empty', text: '$optionsHint on a song to add it here.'),
            rows: [WheelRow('Search for music', chevron: true, onSelect: app.openSearch)],
          );
        }
        return WheelList(
          initial: s.index + 1,
          header: s.sourceLabel == null
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
                  child: Text('From ${s.sourceLabel}', style: readingText(skin.soft), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
          rows: [
            WheelRow('Save as playlist', glyph: Glyph.plus, chevron: true, onSelect: () => _save(app, s)),
            for (var i = 0; i < s.queue.length; i++)
              queueRow(app, s, i),
          ],
        );
      },
    );
  }
}

/// One song of the queue. The same song can be queued twice, so the marker follows the place, not the song.
WheelRow queueRow(App app, PlayerSnapshot s, int i) {
  final t = s.queue[i];
  final row = trackRow(app, t, onSelect: () => app.attempt(() => app.player.jumpTo(i)), extra: [
    WheelRow('Remove from queue', onSelect: () {
      app.nav.pop();
      // The queue may have moved on while the options were open.
      final now = app.player.state.value.queue;
      final at = i < now.length && now[i] == t ? i : now.indexOf(t);
      if (at >= 0) app.attempt(() => app.player.removeAt(at), done: 'Removed from the queue.');
    }),
  ]);
  return WheelRow(row.label,
      sub: row.sub, detail: row.detail, playing: i == s.index, onSelect: row.onSelect, onMore: row.onMore);
}
