library;

import 'dart:math';

import 'package:flutter/widgets.dart';

import '../core/models.dart';
import '../device/device_nav.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import 'app.dart';
import 'text_entry.dart';
import 'tracks.dart';

class PlaylistsScreen extends StatelessWidget {
  const PlaylistsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final lists = app.library.playlists;
        return WheelList(
          // Someone with playlists most likely wants one of them.
          initial: lists.isEmpty ? 0 : 1,
          header: lists.isEmpty
              ? const MessagePanel(
                  glyph: Glyph.play,
                  title: 'No playlists yet',
                  text: 'Make one here. To add a song, hold the centre button on it and choose Add to a playlist.',
                )
              : null,
          rows: [
            WheelRow('New playlist', glyph: Glyph.plus, chevron: true, onSelect: () async {
              final id = await newPlaylist(app);
              if (id != null) openPlaylist(app, id);
            }),
            for (final l in lists)
              WheelRow(l.title, sub: playlistSize(l), chevron: true, onSelect: () => openPlaylist(app, l.id)),
          ],
        );
      },
    );
  }
}

/// 12 songs, 48 min. Left at the number of songs while no length is known.
String playlistSize(Playlist l) {
  final songs = l.tracks.isEmpty ? 'Empty' : count(l.tracks.length, 'song'), d = l.length;
  if (d <= Duration.zero) return songs;
  return '$songs, ${d.inHours == 0 ? left(d) : '${d.inHours} h ${d.inMinutes % 60} min'}';
}

void openPlaylist(App app, String id) {
  final l = app.library.playlist(id);
  if (l != null) app.nav.push<void>(l.title, (_) => PlaylistScreen(id: id));
}

const _maxName = 60;

/// Asks for a name and makes the playlist. Completes with its id, or with null when cancelled.
Future<String?> newPlaylist(App app, {List<Track> tracks = const [], String name = ''}) async {
  Playlist? made;
  await TextEntry.open(
    app,
    'New playlist',
    TextEntry(
      hint: 'Name of the playlist',
      initial: name.characters.take(_maxName).toString(),
      maxLength: _maxName,
      done: tracks.isEmpty ? 'Make playlist' : 'Save playlist',
      check: (name) async => made = await app.library.createPlaylist(name, tracks: tracks),
    ),
  );
  return made?.id;
}

class PlaylistScreen extends StatelessWidget {
  const PlaylistScreen({super.key, required this.id});
  final String id;

  Future<void> _playAll(App app, Playlist l, {required bool shuffle}) async {
    // YouTube may be switched off; starting with one of its songs would play nothing at all.
    final may = [for (final (i, t) in l.tracks.indexed) if (app.allowed(t)) i];
    final start = may.isEmpty ? 0 : may[shuffle ? Random().nextInt(may.length) : 0];
    if (await app.attempt(() => app.player.setShuffle(shuffle))) app.play(l.tracks, start, label: l.title);
  }

  /// Changes the songs as they are now; they may have changed while the options were open.
  Future<bool> _change(App app, void Function(List<Track> songs) change, String done) => app.attempt(() async {
        final l = app.library.playlist(id);
        if (l == null) throw const AppFailure(FailureKind.storage, 'That playlist no longer exists.');
        final songs = [...l.tracks];
        change(songs);
        await app.library.savePlaylist(l.copyWith(tracks: songs));
      }, done: done);

  void _move(App app, Track t, int by) {
    final songs = app.library.playlist(id)?.tracks ?? const [], at = songs.indexOf(t), to = at + by;
    if (at < 0) return app.nav.say('That song is no longer in the playlist.');
    if (to < 0) return app.nav.say('This is already the first song.');
    if (to >= songs.length) return app.nav.say('This is already the last song.');
    _change(app, (s) => s.insert(to, s.removeAt(at)), 'Now number ${to + 1} of ${songs.length}.');
  }

  Future<void> _rename(App app, DevicePage page) async {
    final old = app.library.playlist(id);
    if (old == null) return;
    await TextEntry.open(
      app,
      'Rename playlist',
      TextEntry(
        hint: 'Name of the playlist',
        initial: old.title,
        maxLength: _maxName,
        done: 'Save',
        check: (name) async {
          final now = app.library.playlist(id);
          if (now != null) await app.library.savePlaylist(now.copyWith(title: name));
        },
      ),
    );
    final now = app.library.playlist(id);
    if (now != null) page.title.value = now.title;
  }

  Future<void> _delete(App app, Playlist l) async {
    final yes = await app.nav.push<bool>(
        'Delete playlist',
        (_) => WheelList(
              header: MessagePanel(
                  glyph: Glyph.warn,
                  title: 'Delete ${l.title}?',
                  text: 'The playlist cannot be brought back. Your songs and downloads stay.'),
              rows: [
                WheelRow('Keep the playlist', onSelect: () => app.nav.pop(false)),
                WheelRow('Delete the playlist', onSelect: () => app.nav.pop(true)),
              ],
            ));
    if (yes != true) return;
    if (await app.attempt(() => app.library.deletePlaylist(id), done: 'Playlist deleted.')) app.nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context), page = PageScope.of(context).page;
    return ListenableBuilder(
      listenable: Listenable.merge([app.library, app.player.state]),
      builder: (_, _) {
        final l = app.library.playlist(id);
        if (l == null) {
          return WheelList(
            header: const MessagePanel(glyph: Glyph.play, title: 'This playlist is gone', text: 'It was deleted.'),
            rows: [WheelRow('Back', onSelect: app.nav.pop)],
          );
        }
        final songs = l.tracks;
        return WheelList(
          header: songs.isEmpty
              ? const MessagePanel(
                  glyph: Glyph.play,
                  title: 'No songs in it yet',
                  text: 'Hold the centre button on any song and choose Add to a playlist.')
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
                  child: Text(playlistSize(l), style: readingText(skin.soft)),
                ),
          rows: [
            if (songs.isEmpty)
              WheelRow('Search for music', chevron: true, onSelect: app.openSearch)
            else ...[
              WheelRow('Play all', glyph: Glyph.play, onSelect: () => _playAll(app, l, shuffle: false)),
              WheelRow('Shuffle play', glyph: Glyph.shuffle, onSelect: () => _playAll(app, l, shuffle: true)),
            ],
            for (final (i, t) in songs.indexed)
              trackRow(app, t, onSelect: () => app.play(songs, i, label: l.title), extra: [
                if (songs.length > 1) ...[
                  WheelRow('Move up', onSelect: () => _move(app, t, -1)),
                  WheelRow('Move down', onSelect: () => _move(app, t, 1)),
                ],
                WheelRow('Remove from this playlist', onSelect: () {
                  app.nav.pop();
                  _change(app, (s) => s.remove(t), 'Removed from ${l.title}.');
                }),
              ]),
            WheelRow('Rename', chevron: true, onSelect: () => _rename(app, page)),
            WheelRow('Delete playlist', chevron: true, onSelect: () => _delete(app, l)),
          ],
        );
      },
    );
  }
}

/// Choosing a playlist for one song.
class PickPlaylist extends StatelessWidget {
  const PickPlaylist({super.key, required this.track});
  final Track track;

  Future<void> _add(App app, Playlist l) async {
    var added = false;
    if (!await app.attempt(() async => added = await app.library.addToPlaylist(l.id, track))) return;
    if (!added) return app.nav.say('It is already in ${l.title}.');
    app.nav.pop();
    app.nav.say('Added to ${l.title}.');
  }

  Future<void> _new(App app) async {
    final id = await newPlaylist(app, tracks: [track]);
    if (id == null) return;
    app.nav.pop();
    app.nav.say('Added to ${app.library.playlist(id)?.title}.');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final lists = app.library.playlists;
        return WheelList(
          initial: lists.isEmpty ? 0 : 1,
          header: SongHeading(track),
          rows: [
            WheelRow('New playlist', glyph: Glyph.plus, chevron: true, onSelect: () => _new(app)),
            for (final l in lists)
              () {
                final has = l.tracks.contains(track);
                return WheelRow(l.title,
                    sub: has ? 'Already in it' : playlistSize(l), glyph: has ? Glyph.check : null, onSelect: () => _add(app, l));
              }(),
          ],
        );
      },
    );
  }
}
