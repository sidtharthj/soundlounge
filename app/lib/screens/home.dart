library;

import 'package:flutter/widgets.dart';

import '../device/wheel_list.dart';
import 'app.dart';
import 'downloads.dart';
import 'files.dart';
import 'mixtapes.dart';
import 'playlists.dart';
import 'settings.dart';
import 'spotify.dart';
import 'tracks.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), lib = app.library;
    void open(String title, Widget page) => app.nav.push<void>(title, (_) => page);
    return ListenableBuilder(
      listenable: Listenable.merge([lib, app.player.state]),
      builder: (context, _) {
        final now = app.player.state.value.current;
        return WheelList(rows: [
          WheelRow('Now playing', detail: now?.title, chevron: true, onSelect: app.openNowPlaying),
          WheelRow('Search', chevron: true, onSelect: app.openSearch),
          WheelRow('Playlists', detail: _n(lib.playlists.length), chevron: true, onSelect: () => open('Playlists', const PlaylistsScreen())),
          if (app.spotify != null) WheelRow('Spotify', chevron: true, onSelect: () => open('Spotify', const SpotifyScreen())),
          WheelRow('Mixtapes', detail: _n(lib.mixtapes.length), chevron: true, onSelect: () => open('Mixtapes', const MixtapesScreen())),
          WheelRow('Liked songs', detail: _n(lib.liked.length), chevron: true, onSelect: () => open('Liked songs', const LikedScreen())),
          WheelRow('Recent', detail: _n(lib.recent.length), chevron: true, onSelect: () => open('Recent', const RecentScreen())),
          WheelRow('Downloads', detail: _n(lib.downloaded.length), chevron: true, onSelect: () => open('Downloads', const DownloadsScreen())),
          WheelRow('My files', detail: _n(lib.files.length), chevron: true, onSelect: () => open('My files', const FilesScreen())),
          WheelRow('Settings', chevron: true, onSelect: () => open('Settings', const SettingsScreen())),
        ]);
      },
    );
  }

  static String? _n(int n) => n == 0 ? null : '$n';
}
