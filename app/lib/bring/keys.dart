/// The keys this build was made with, for reading the user's own playlists and for the sync. They are not in the repository:
/// docs/KEYS.md says how to get and use your own. Without them the app works as ever, and leaves the sign-in out.
library;

import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../data/local_library.dart';
import '../sync/drive.dart';
import '../sync/google_sync.dart';
import 'doorway.dart';
import 'google_lists.dart';
import 'spotify_lists.dart';
import 'wanted.dart';

const _googleId = String.fromEnvironment('GOOGLE_CLIENT_ID');
const _googleSecret = String.fromEnvironment('GOOGLE_CLIENT_SECRET');
const _spotifyId = String.fromEnvironment('SPOTIFY_CLIENT_ID');

List<ListAccount> listAccounts() => [
      if (_googleId.isNotEmpty && _googleSecret.isNotEmpty) GoogleLists(clientId: _googleId, clientSecret: _googleSecret),
      if (_spotifyId.isNotEmpty)
        SpotifyLists(
          clientId: _spotifyId,
          doorway: () => Platform.isAndroid ? AppLinkDoorway() : LoopbackDoorway(),
          openBrowser: (page) => launchUrl(page, mode: LaunchMode.externalApplication),
        ),
    ];

/// [dir] holds what this device remembers of it.
GoogleSync? googleSync(LocalLibrary library, Directory dir) => _googleId.isEmpty || _googleSecret.isEmpty
    ? null
    : GoogleSync(library: library, cloud: GoogleDrive(clientId: _googleId, clientSecret: _googleSecret), dir: dir);
