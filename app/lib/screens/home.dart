library;

import 'package:flutter/widgets.dart';

import '../device/wheel_list.dart';
import 'account.dart';
import 'app.dart';
import 'files.dart';
import 'mixtapes.dart';
import 'playlists.dart';
import 'settings.dart';
import 'tracks.dart';

/// One way on from home: a row there, and a preset key on the stereo.
class HomeEntry {
  const HomeEntry(this.title, this._page, {this.short, this.detail});
  final String title;
  final Widget _page;

  /// For a key too narrow for the title.
  final String? short;
  final String? detail;

  /// Its name on a key that has room. Nobody needs to be told which account.
  String get long => title == 'YouTube account' ? 'Account' : title;

  String get name => switch (title) { 'Now playing' => 'now', 'Search' => 'search', _ => title };

  /// These two open on top of wherever the user is, as their own keys do.
  bool get onTop => name == 'now' || name == 'search';

  void open(App app, {bool fresh = false}) => switch (name) {
        'now' => app.openNowPlaying(),
        'search' => app.openSearch(),
        _ => app.nav.push<void>(title, (_) => _page, name: name, fresh: fresh),
      };
}

List<HomeEntry> homeEntries(App app) {
  final lib = app.library;
  String? n(int n) => n == 0 ? null : '$n';
  return [
    HomeEntry('Now playing', const SizedBox(), short: 'Playing', detail: app.player.state.value.current?.title),
    const HomeEntry('Search', SizedBox()),
    if (app.youtube != null)
      HomeEntry('YouTube account', const AccountScreen(), short: 'Account', detail: signedIn(app) ? 'Signed in' : 'Guest'),
    HomeEntry('Playlists', const PlaylistsScreen(), detail: n(lib.playlists.length)),
    HomeEntry('Mixtapes', const MixtapesScreen(), detail: n(lib.mixtapes.length)),
    HomeEntry('Liked songs', const LikedScreen(), short: 'Liked', detail: n(lib.liked.length)),
    HomeEntry('Recent', const RecentScreen(), detail: n(lib.recent.length)),
    HomeEntry('My files', const FilesScreen(), short: 'Files', detail: n(lib.files.length)),
    const HomeEntry('Settings', SettingsScreen()),
  ];
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state]),
      builder: (context, _) => WheelList(rows: [
        for (final e in homeEntries(app))
          WheelRow(e.title, detail: e.detail, chevron: true, onSelect: () => e.open(app)),
      ]),
    );
  }
}
