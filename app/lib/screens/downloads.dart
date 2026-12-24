library;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import 'app.dart';
import 'tracks.dart';

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key, this.target});
  final TapeTarget? target;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), lib = app.library, skin = SkinScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([lib, app.started, app.player.state]),
      builder: (_, _) {
        final done = lib.downloaded, to = target;
        final open = [
          for (final t in app.started.value)
            if (!done.contains(t) && lib.download(t.id).status != DownloadStatus.none) t,
        ];
        if (done.isEmpty && open.isEmpty) {
          return WheelList(
            header: const MessagePanel(
              glyph: Glyph.down,
              title: 'No downloads yet',
              text: 'Hold the centre button on a song and choose download. It then plays without a connection.',
            ),
            rows: [WheelRow('Search for music', chevron: true, onSelect: app.openSearch)],
          );
        }
        return WheelList(
          header: Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
            child: Text('${count(done.length, 'song')}, ${megabytes(lib.downloadedBytes)}', style: readingText(skin.soft)),
          ),
          rows: [
            if (to == null)
              for (final t in open)
                () {
                  final d = lib.download(t.id);
                  return switch (d.status) {
                    DownloadStatus.failed => WheelRow(t.title,
                        sub: d.error ?? 'The download stopped. Select to try again.',
                        detail: 'Retry',
                        glyph: Glyph.warn,
                        onSelect: () => app.download(t),
                        onMore: () => openSongOptions(app, t)),
                    _ => trackRow(app, t,
                        glyph: Glyph.down,
                        detail: d.status == DownloadStatus.running ? '${(d.progress * 100).round()}%' : 'Waiting',
                        onSelect: () => openSongOptions(app, t)),
                  };
                }(),
            for (var i = 0; i < done.length; i++)
              trackRow(app, done[i],
                  onSelect: to == null ? () => app.play(done, i, label: 'Downloads') : () => app.addToTape(to, done[i])),
          ],
        );
      },
    );
  }
}
