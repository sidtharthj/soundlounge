/// The app around the device: skin, text size limits, system back, and the start-up screens.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../desktop/desktop_window.dart';
import '../device/device_nav.dart';
import '../device/device_shell.dart';
import '../device/feedback.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_input.dart';
import '../device/wheel_list.dart';
import 'app.dart';

class DeviceApp extends StatelessWidget {
  const DeviceApp({super.key, required this.app});
  final App app;

  @override
  Widget build(BuildContext context) => AppScope(
        app: app,
        child: _Frame(
          child: ListenableBuilder(
            listenable: Listenable.merge([app.library, app.trySkin]),
            builder: (_, child) =>
                _Skinned(skin: Skin.at(app.trySkin.value ?? app.library.setting('skin', 0)), child: child!),
            child: ListenableBuilder(
              listenable: app.nav,
              builder: (_, child) => PopScope(
                canPop: !app.nav.canPop,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) app.input.menu();
                },
                child: child!,
              ),
              child: DeviceShell(input: app.input, player: app.player, housing: desktopHousing),
            ),
          ),
        ),
      );
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => WidgetsApp(
        title: 'SoundLounge',
        color: Skin.all.first.shell,
        debugShowCheckedModeBanner: false,
        // The keys belong to the wheel, not to moving focus around.
        shortcuts: const {},
        pageRouteBuilder: <T>(settings, builder) =>
            PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
        home: child,
        builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: 1, maxScaleFactor: 1.5, child: child!),
      );
}

class _Skinned extends StatelessWidget {
  const _Skinned({required this.skin, required this.child});
  final Skin skin;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final icons = skin.shellPrint.computeLuminance() > 0.5 ? Brightness.light : Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: const Color(0x00000000),
        systemNavigationBarColor: const Color(0x00000000),
        statusBarIconBrightness: icons,
        statusBarBrightness: icons == Brightness.light ? Brightness.dark : Brightness.light,
        systemNavigationBarIconBrightness: icons,
        systemNavigationBarContrastEnforced: false,
      ),
      child: SkinScope(skin: skin, child: child),
    );
  }
}

/// The device before the library is open, or when it could not be opened. The wheel already works.
class StartScreen extends StatefulWidget {
  const StartScreen({super.key, this.error, this.retry});
  final Object? error;
  final VoidCallback? retry;
  @override
  State<StartScreen> createState() => _StartScreenState();
}

class _StartScreenState extends State<StartScreen> {
  final _player = _SilentPlayer();
  late final DeviceNav _nav = DeviceNav('SoundLounge', (_) => _page());
  late final WheelInput _input =
      WheelInput(nav: _nav, player: _player, feedback: const NoFeedback(), openSearch: () {});

  Widget _page() {
    final e = widget.error;
    if (e == null) {
      return const WheelList(rows: [], header: MessagePanel(busy: true, title: 'Starting', text: ''));
    }
    return WheelList(
      header: MessagePanel(
        glyph: Glyph.warn,
        title: 'SoundLounge could not start',
        text: e is AppFailure
            ? e.message
            : 'Your music data could not be opened. Check that the device has free space, then try again. Nothing was deleted.',
      ),
      rows: [
        WheelRow('Try again', onSelect: widget.retry),
        WheelRow('Copy error details', onSelect: () async {
          await Clipboard.setData(ClipboardData(text: '$e'));
          _nav.say('Copied.');
        }),
      ],
    );
  }

  @override
  void dispose() {
    _input.dispose();
    _nav.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _Frame(child: _Skinned(skin: Skin.all.first, child: DeviceShell(input: _input, player: _player, housing: desktopHousing)));
}

class _SilentPlayer implements Player {
  @override
  final ValueListenable<PlayerSnapshot> state = ValueNotifier(const PlayerSnapshot());
  @override
  final ValueListenable<Duration> position = ValueNotifier(Duration.zero);
  @override
  final ValueListenable<Duration> duration = ValueNotifier(Duration.zero);
  @override
  final ValueListenable<Duration?> sleepRemaining = ValueNotifier(null);
  @override
  void setSleepTimer(Duration? d) {}

  /// Nothing can be played yet, so every request is already finished.
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}
