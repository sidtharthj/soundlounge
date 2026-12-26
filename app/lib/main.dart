import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'audio/device_player.dart';
import 'audio/just_audio_engine.dart';
import 'audio/media_session.dart';
import 'audio/routing_engine.dart';
import 'bring/keys.dart';
import 'data/app_folder.dart';
import 'data/local_library.dart';
import 'desktop/desktop_window.dart';
import 'device/dithered_art.dart';
import 'screens/app.dart';
import 'screens/device_app.dart';
import 'screens/settings.dart' show appVersion;
import 'screens/system.dart';
import 'screens/update.dart';
import 'update/installers.dart';
import 'update/updater.dart';
import 'source/youtube_source.dart';
import 'sync/google_sync.dart';
import 'youtube/youtube_player.dart';

Future<void> main() async {
  // What went wrong can hold searches and file names, which are nobody else's business.
  if (kReleaseMode) debugPrint = (_, {wrapWidth}) {};
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final font in const ['Pixelify Sans', 'Atkinson Hyperlegible', 'Righteous']) {
      final file = 'assets/OFL-${font.replaceAll(' ', '')}.txt';
      yield LicenseEntryWithLineBreaks([font], await rootBundle.loadString(file));
    }
    if (Platform.isWindows) yield LicenseEntryWithLineBreaks(['mpv and FFmpeg'], await rootBundle.loadString('assets/LGPL-mpv.txt'));
  });
  openDesktopWindow();
  runApp(const Root());
}

/// Builds the real parts and joins them together.
Future<App> compose() async {
  // First, because a retry after it fails must not leave a second library open on the same files.
  final engine = JustAudioEngine();
  try {
    return await _composeWith(engine);
  } catch (_) {
    unawaited(engine.dispose().catchError((Object _) {}));
    rethrow;
  }
}

/// Only the released app updates itself: a build made from the code would be replaced by an older one.
Updater? _updater() {
  final installer = systemInstaller();
  return installer == null || !kReleaseMode
      ? null
      : Updater(current: Version.parse(appVersion)!, installer: installer, folder: updateFolder);
}

Future<App> _composeWith(JustAudioEngine engine) async {
  final support = await appFolder();
  final lib = await LocalLibrary.open(dir: Directory(p.join(support.path, 'library')));
  final youtube = YouTubePlayer();
  final player = DevicePlayer(
    library: lib,
    engine: RoutingEngine(engine, {'youtube': youtube.engine}),
    focus: await openSoundFocus(),
    onDuration: (t, d) => unawaited(lib.updateFileDuration(t.id, d)),
  );
  final sync = googleSync(lib, Directory(p.join(support.path, 'sync')));
  unawaited(sync?.start());
  unawaited(attachMediaSession(player));
  return App(
    library: lib,
    music: YouTubeSource(),
    player: player,
    system: const DeviceSystem(),
    art: ArtStore(),
    youtube: youtube,
    updates: _updater(),
    accounts: listAccounts(),
    sync: sync,
  );
}

class Root extends StatefulWidget {
  const Root({super.key, this.start = compose});
  final Future<App> Function() start;
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  App? _app;
  Object? _error;
  AppLifecycleListener? _life;
  UpdateWatch? _watch;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onExitRequested: _onExit);
    _start();
  }

  /// Writes everything down before the window closes. Trouble while doing so must not keep it open.
  Future<AppExitResponse> _onExit() async {
    final app = _app;
    if (app == null) return AppExitResponse.exit;
    try {
      // Before the library is closed: this may still bring something in.
      if (app.sync case final GoogleSync s) await s.finish(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('Sync did not finish cleanly: $e');
    }
    try {
      await app.player.dispose().timeout(const Duration(seconds: 2), onTimeout: () {});
      if (app.library case final LocalLibrary l) await l.close().timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('Closing did not finish cleanly: $e');
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _watch?.dispose();
    _life?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final app = await widget.start();
      attachDesktop(app);
      if (!mounted) return;
      _watch = UpdateWatch(app);
      setState(() => _app = app);
    } catch (e, st) {
      debugPrint('Start-up failed: $e\n$st');
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_app case final app?) return DeviceApp(app: app);
    return StartScreen(
      key: ValueKey(_error == null),
      error: _error,
      retry: () {
        setState(() => _error = null);
        _start();
      },
    );
  }
}
