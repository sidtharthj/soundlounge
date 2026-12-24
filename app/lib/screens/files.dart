library;

import 'package:flutter/widgets.dart';

import '../device/pixel.dart';
import '../device/wheel_list.dart';
import 'app.dart';
import 'tracks.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, this.target});
  final TapeTarget? target;
  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  bool _busy = false;

  Future<void> _add() async {
    if (_busy) return;
    final app = AppScope.of(context);
    setState(() => _busy = true);
    await app.attempt(() async {
      final paths = await app.system.pickAudio();
      if (paths.isEmpty) return;
      final n = await app.library.addFiles(paths);
      app.nav.say(n == 0 ? 'Nothing new to add. Those files are already here, or are not audio.' : 'Added ${count(n, 'song')}.');
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return LibraryTracks(
      tracks: (l) => l.files,
      label: 'My files',
      target: widget.target,
      emptyGlyph: Glyph.folder,
      emptyTitle: 'No files yet',
      emptyText: 'Add music you already have. The files stay where they are and are never changed.',
      lead: [WheelRow(_busy ? 'Adding files' : 'Add files', glyph: Glyph.plus, onSelect: _add)],
      extra: (t) => [
        WheelRow('Remove from this list', onSelect: () {
          app.nav.pop();
          app.attempt(() => app.library.removeFile(t.id), done: 'Removed from the list. The file itself is still there.');
        }),
      ],
    );
  }
}
