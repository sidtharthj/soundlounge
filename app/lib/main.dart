import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'audio/device_player.dart';
import 'audio/just_audio_engine.dart';
import 'audio/media_session.dart';
import 'core/models.dart';
import 'data/local_library.dart';
import 'device/dithered_art.dart';
import 'screens/app.dart';
import 'screens/device_app.dart';
import 'screens/system.dart';
import 'source/sources.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final font in const ['Pixelify Sans', 'Atkinson Hyperlegible']) {
      final file = 'assets/OFL-${font.replaceAll(' ', '')}.txt';
      yield LicenseEntryWithLineBreaks([font], await rootBundle.loadString(file));
    }
  });
  if (Platform.isWindows || Platform.isMacOS) _arrangeWindow();
  runApp(const Root());
}

void _arrangeWindow() {
  try {
    final windows = WindowManager.instance;
    final window = windows.getCurrent() ?? windows.getAll().firstOrNull;
    if (window == null) return; // The runner still shows it, at its own size.
    window
      ..title = 'SoundLounge'
      ..minimumSize = const Size(360, 640).toNative()
      ..setSize(const Size(420, 800).toNative(), false)
      ..center()
      ..show()
      ..focus();
  } catch (e) {
    // A window of the wrong size is still a usable window.
    debugPrint('The window could not be arranged: $e');
  }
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

Future<App> _composeWith(JustAudioEngine engine) async {
  LocalLibrary? library;
  final sources = createSources(
    fileLookup: (id) {
      for (final t in library?.files ?? const <Track>[]) {
        if (t.id == id) return t;
      }
      return null;
    },
  );
  final support = await getApplicationSupportDirectory();
  final lib = library = await LocalLibrary.open(dir: Directory(p.join(support.path, 'library')), sources: sources);
  final player = DevicePlayer(
    sources: sources,
    library: lib,
    engine: engine,
    focus: await openSoundFocus(),
    onDuration: (t, d) => unawaited(lib.updateFileDuration(t.id, d)),
  );
  unawaited(attachMediaSession(player));
  return App(
    library: lib,
    sources: sources,
    player: player,
    system: const DeviceSystem(),
    art: ArtStore(),
    canDownload: canDownloadTrack,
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
      await app.player.dispose().timeout(const Duration(seconds: 2), onTimeout: () {});
      if (app.library case final LocalLibrary l) await l.close().timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('Closing did not finish cleanly: $e');
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _life?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final app = await widget.start();
      if (mounted) setState(() => _app = app);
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
