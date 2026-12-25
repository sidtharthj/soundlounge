/// The app as an object on the desktop: where it lies, dragging, tray, and filling the screen. Windows and macOS only.
/// What it looks like without its frame is up to windows/runner/device_frame.cpp and
/// macos/Runner/MainFlutterWindow.swift, which also know the smallest size.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:nativeapi/nativeapi.dart' as native;

import '../core/contracts.dart';
import '../device/device_shell.dart';
import '../screens/app.dart';

/// What the body of the device can do, or null where there is no window to do it with.
Housing? desktopHousing;

/// Called once, before the first frame. The window is still hidden.
void openDesktopWindow() {
  if (!Platform.isWindows && !Platform.isMacOS) return;
  try {
    final windows = native.WindowManager.instance;
    final window = windows.getCurrent() ?? windows.getAll().firstOrNull;
    if (window != null) desktopHousing = DesktopWindow(window);
  } catch (e) {
    // The runner still shows the window after a while.
    debugPrint('The window could not be found: $e');
  }
}

/// Called once the app is running: puts the window where it was, shows it, and adds the tray icon.
void attachDesktop(App app) {
  if (desktopHousing case final DesktopWindow d) d._attach(app);
}

/// [saved] as "x,y,width,height", or null when it is damaged or lies on a screen that is gone.
Rect? placeOnScreens(String saved, List<Rect> screens) {
  final n = [for (final part in saved.split(',')) double.tryParse(part)];
  if (n.length != 4 || n.any((v) => v == null || !v.isFinite)) return null;
  var r = Rect.fromLTWH(n[0]!, n[1]!, n[2]!, n[3]!);
  if (r.width < 100 || r.height < 100 || screens.isEmpty) return null;
  // Larger than all screens together, for example after one was unplugged: its edges would be out of reach.
  final all = screens.reduce((a, b) => a.expandToInclude(b));
  if (r.width > all.width || r.height > all.height) {
    final fit = min(all.width / r.width, all.height / r.height);
    final size = Size(max(r.width * fit, 250), max(r.height * fit, 336));
    r = Offset(all.left + (all.width - size.width) / 2, all.top) & size;
  }
  // Enough has to show to get hold of it.
  final reachable = screens.any((s) {
    final seen = s.intersect(r);
    return seen.width >= 80 && seen.height >= 80;
  });
  return reachable ? r : null;
}

/// [now] grown to at least [least] around its middle, as far as [screen] allows.
Rect roomFor(Rect now, Size least, Rect screen) {
  final w = min(max(now.width, least.width), max(now.width, screen.width));
  final h = min(max(now.height, least.height), max(now.height, screen.height));
  double start(double middle, double size, double from, double to) =>
      max(from, min(middle - size / 2, to - size));
  return Rect.fromLTWH(start(now.center.dx, w, screen.left, screen.right),
      start(now.center.dy, h, screen.top, screen.bottom), w, h);
}

/// The device's size while something needs more room, as signing in does on macOS.
class SpareRoom {
  /// What is needed at the moment. It may be asked for while the device fills the screen, and counts afterwards.
  Size? least;

  /// Where the device lay before it was enlarged.
  Rect? before;

  /// Where a device at [now] has to go. Null: it stays.
  Rect? next(Rect now, List<Rect> screens) {
    final least = this.least, before = this.before;
    if (least == null) {
      this.before = null;
      return before;
    }
    if (before != null || screens.isEmpty) return null;
    final room = roomFor(now, least, screens.firstWhere((s) => s.contains(now.center), orElse: () => screens.first));
    if (room.size == now.size) return null;
    this.before = now;
    return room;
  }
}

/// Where a device that last lay at [spot] belongs on what is left of the [screens]. Null: it is there already.
Rect? placeAfterBig(Rect now, Rect spot, List<Rect> screens) {
  bool same(Rect a, Rect b) => (a.topLeft - b.topLeft).distance < 2 && (a.bottomRight - b.bottomRight).distance < 2;
  final onScreen = placeOnScreens('${spot.left},${spot.top},${spot.width},${spot.height}', screens);
  if (onScreen == null && screens.isNotEmpty) {
    // Its screen is gone.
    return Alignment.center.inscribe(spot.size, screens.first);
  }
  return onScreen == null || same(now, onScreen) ? null : onScreen;
}

/// macOS changes the size and says [fullScreen] at slightly different moments. The size decides, so that the
/// layout changes with it: [pocket] is the size the device had before.
bool isBigOnMac(Size now, {required bool fullScreen, required Size? pocket, required List<Size> screens}) {
  bool like(Size a) => (a.width - now.width).abs() < 2 && (a.height - now.height).abs() < 2;
  if (pocket != null && like(pocket)) return false;
  // Beside a camera in the screen, a strip at the top stays free.
  return fullScreen || screens.any((s) => now.width >= s.width - 1 && now.height >= s.height * 0.93);
}

/// Whether closing the window should leave the music on. YouTube's player stops when it is hidden.
bool keepsPlaying(PlayerSnapshot s) =>
    (s.status == PlayerStatus.playing || s.status == PlayerStatus.loading) && !(s.current?.isYouTube ?? false);

/// Version 2.1 started much larger and remembered that as 'windowPlace', which is left alone.
const _placeKey = 'windowSpot';

class DesktopWindow with WidgetsBindingObserver implements Housing {
  DesktopWindow(this._window) {
    WidgetsBinding.instance.addObserver(this);
    // Starting usually takes less than this. When it does not, the starting screen is worth seeing.
    _late = Timer(const Duration(milliseconds: 1500), _show);
  }

  final native.Window _window;
  late final Timer _late;
  App? _app;
  native.TrayIcon? _tray;
  final List<void Function()> _refreshMenus = [];
  late final native.Menu _menu = _buildMenu(tray: false);
  Timer? _place, _hiding;

  final SpareRoom _spare = SpareRoom();
  Rect? _enlarged;

  /// Where the device lies, or lay before it filled the screen. This is what gets remembered.
  Rect? _spot;
  bool _shown = false;

  void _show() {
    _late.cancel();
    _shown = true;
    // On macOS the window has to be there for Flutter to start, so it is see-through until now.
    if (Platform.isMacOS) _window.opacity = 1;
    _window
      ..restore()
      ..show()
      ..focus();
  }

  Future<void> _attach(App app) async {
    _app = app;
    try {
      final place = placeOnScreens(app.library.setting(_placeKey, ''), _screens());
      if (place != null && !_shown) _moveTo(place);
      _spot = _bounds;
      _window.isAlwaysOnTop = _onTop;
      // The manager's own events come too late to keep a window from closing.
      _window.addListener(_onWindow);
      AppLifecycleListener(onExitRequested: () async {
        _leave();
        return AppExitResponse.exit;
      });
      _addTray();
      app.player.state.addListener(_onPlayer);
    } catch (e) {
      debugPrint('The window could not be set up: $e');
    }
    // Shown with the device already drawn in its own colour, so nothing flashes.
    await Future.any([_twoFrames(), Future<void>.delayed(const Duration(milliseconds: 500))]);
    if (!_shown) _show();
  }

  static List<Rect> _screens() => [
        for (final d in native.DisplayManager.instance.getAll())
          Rect.fromLTWH(d.workArea.x, d.workArea.y, d.workArea.width, d.workArea.height),
      ];

  Rect get _bounds {
    final b = _window.bounds;
    return Rect.fromLTWH(b.x, b.y, b.width, b.height);
  }

  void _moveTo(Rect r) =>
      _window.bounds = native.Rectangle(x: r.left, y: r.top, width: r.width, height: r.height);

  Future<void> _twoFrames() async {
    for (var i = 0; i < 2; i++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void _onWindow(native.WindowEvent e) {
    switch (e) {
      case native.WindowMovedEvent() || native.WindowResizedEvent():
        _notePlace();
      case native.WindowEnteredFullScreenEvent() || native.WindowExitedFullScreenEvent():
        _became(_window.isFullScreen);
        _settle(null);
      case native.WindowCloseRequestedEvent(:final request):
        final app = _app;
        if (app != null && keepsPlaying(app.player.state.value) && request.cancel()) {
          _hide(app);
        } else {
          _leave();
        }
      default:
    }
  }

  bool get _loose =>
      _spare.before == null && !_big.value && !_filling && _window.isVisible && !_window.isMinimized;

  void _notePlace() {
    if (_app == null || !_loose) return;
    // On macOS it may be on its way to filling the screen.
    if (Platform.isWindows) _spot = _bounds;
    _place?.cancel();
    _place = Timer(const Duration(milliseconds: 600), _savePlace);
  }

  void _savePlace() {
    _place?.cancel();
    _place = null;
    if (_loose) _spot = _bounds;
    final app = _app, r = _spot;
    if (app == null || r == null) return;
    final place = [r.left, r.top, r.width, r.height].map((v) => v.toStringAsFixed(1)).join(',');
    app.library.setSetting(_placeKey, place).ignore();
  }

  /// Out of sight, but playing on. The first time it says so before it goes.
  void _hide(App app) {
    final again = _hiding != null || app.library.setting('trayKnown', false);
    _hiding?.cancel();
    if (again) {
      _hiding = null;
      _window.hide();
      return;
    }
    app.nav.say(Platform.isMacOS
        ? 'Still playing. Find SoundLounge in the menu bar.'
        : 'Still playing. Find SoundLounge by the clock.');
    app.library.setSetting('trayKnown', true).ignore();
    _hiding = Timer(const Duration(milliseconds: 3000), () {
      _hiding = null;
      _window.hide();
    });
  }

  /// Saving can take a moment after this; nobody needs to watch.
  void _leave() {
    _late.cancel();
    _hiding?.cancel();
    if (_place != null) _savePlace();
    _tray?.dispose();
    _tray = null;
    _window.hide();
  }

  @override
  void quit() {
    _leave();
    unawaited(ServicesBinding.instance.exitApplication(AppExitType.cancelable));
  }

  bool get _onTop => _app?.library.setting('onTop', false) ?? false;

  void _toggleOnTop() {
    final on = !_onTop;
    _app?.library.setSetting('onTop', on).ignore();
    // Filling the screen, it would lie over whatever one switches to. Macs see to that themselves.
    _window.isAlwaysOnTop = on && !(Platform.isWindows && _big.value);
    _refresh();
  }

  (DateTime, Rect)? _pressed;

  @override
  void drag() {
    // Twice in the same place, as on any title bar.
    final now = DateTime.now(), at = _bounds, last = _pressed;
    if (last != null && at == last.$2 && now.difference(last.$1).inMilliseconds < 400) {
      _pressed = null;
      return toggleBig();
    }
    _pressed = (now, at);
    if (!_big.value) _window.startDragging();
  }

  @override
  void minimise() {
    // macOS keeps windows that fill the screen from being minimised.
    if (Platform.isMacOS && _window.isFullScreen) {
      _minimiseLater = true;
      _window.isFullScreen = false;
    } else {
      _window.minimize();
    }
  }

  bool _minimiseLater = false;

  @override
  void close() => _window.close();

  final ValueNotifier<bool> _big = ValueNotifier(false);
  @override
  ValueListenable<bool> get big => _big;

  static const _runner = MethodChannel('soundlounge/window');

  /// Only asks for it. [big] follows once the window has its new size, whoever changed it.
  @override
  void toggleBig() {
    if (_place != null) _savePlace();
    if (Platform.isMacOS) {
      _window.isFullScreen = !_window.isFullScreen;
    } else {
      _runner.invokeMethod<void>('big', !_big.value).catchError((Object e) => debugPrint('No other size: $e'));
    }
  }

  void _toggleFromMenu() {
    if (!_window.isVisible || _window.isMinimized) _show();
    toggleBig();
  }

  /// Whether the window fills the screen right now, or is about to. [big] may be a moment behind.
  bool get _filling {
    final now = _bounds.size;
    if (Platform.isWindows) return _window.isMaximized || _drawnAhead(now);
    return isBigOnMac(now,
        fullScreen: _window.isFullScreen, pocket: (_spare.before == null ? _spot : _enlarged)?.size, screens: _wholeScreens());
  }

  static List<Size> _wholeScreens() => [
        for (final d in native.DisplayManager.instance.getAll()) Size(d.size.width, d.size.height),
      ];

  /// On Windows the picture gets its large size before the window, see SetBig in windows/runner/flutter_window.cpp.
  static bool _drawnAhead(Size window) {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final picture = view.physicalSize / view.devicePixelRatio;
    return picture.width > window.width + 2 &&
        _wholeScreens().any((s) => (picture.width - s.width).abs() < 2 && (picture.height - s.height).abs() < 2);
  }

  /// Before the first picture in the new size, so that no picture shows one layout in the other's size.
  @override
  void didChangeMetrics() {
    // Out of sight it has no size, and comes back as it was.
    if (_window.isMinimized) return;
    _became(_filling);
  }

  void _became(bool big) {
    if (big == _big.value) return;
    _big.value = big;
    _refresh();
    // Windows is still in the middle of changing the size. macOS says when it is done.
    final spot = _spot;
    if (Platform.isWindows) Timer.run(() => _settle(spot));
  }

  /// Windows puts it back at [spot] too, but not where a screen or its scaling changed meanwhile.
  void _settle(Rect? spot) {
    if (_app == null) return;
    if (Platform.isWindows) _window.isAlwaysOnTop = _onTop && !_big.value;
    if (_big.value) return;
    if (spot != null && _spare.before == null && !_window.isMinimized) {
      final place = placeAfterBig(_bounds, spot, _screens());
      if (place != null) _moveTo(place);
    }
    _fit();
    if (_minimiseLater) {
      _minimiseLater = false;
      _window.minimize();
    }
  }

  @override
  void enlarge(Size least) {
    _spare.least = least;
    _fit();
  }

  @override
  void shrinkBack() {
    _spare.least = null;
    _fit();
  }

  void _fit() {
    if (_big.value) return;
    final place = _spare.next(_bounds, _screens());
    if (place == null) return;
    _enlarged = _spare.before == null ? null : place;
    _moveTo(place);
  }

  @override
  void menu() {
    if (_app == null) return;
    final at = native.PositioningStrategy.cursorPosition();
    if (at != null) _menu.open(at, native.Placement.bottomStart);
  }

  // Menus

  (bool, bool)? _drawn;

  void _onPlayer() {
    final s = _app!.player.state.value;
    final now = (s.current != null, s.status == PlayerStatus.playing);
    if (now == _drawn) return;
    _drawn = now;
    _refresh();
  }

  void _refresh() {
    for (final f in _refreshMenus) {
      f();
    }
  }

  void _addTray() {
    final icon = native.Image.fromFile(_asset(Platform.isMacOS ? 'assets/tray_mac.png' : 'assets/icon.png'));
    final tray = native.TrayIcon.create();
    if (tray == null) return;
    tray
      ..icon = icon
      ..isIconTemplate = Platform.isMacOS
      ..setTooltip('SoundLounge')
      ..setContextMenu(_buildMenu(tray: true))
      ..setContextMenuTrigger(
          Platform.isMacOS ? native.ContextMenuTrigger.clicked : native.ContextMenuTrigger.rightClicked)
      ..addListener((e) {
        if (e is native.TrayIconClickedEvent && !Platform.isMacOS) _show();
      })
      ..setVisible(true);
    _tray = tray;
  }

  static String _asset(String name) {
    final home = File(Platform.resolvedExecutable).parent;
    return Platform.isMacOS
        ? '${home.parent.path}/Frameworks/App.framework/Resources/flutter_assets/$name'
        : '${home.path}\\data\\flutter_assets\\${name.replaceAll('/', '\\')}';
  }

  native.Menu _buildMenu({required bool tray}) {
    final app = _app!, player = app.player, menu = native.Menu.create()!;

    native.MenuItem add(String label, void Function() act, {bool check = false}) {
      final item = native.MenuItem.createWithLabelAndType(
          label, check ? native.MenuItemType.checkbox : native.MenuItemType.normal)!;
      item.addListener((e) {
        if (e is native.MenuItemClickedEvent) act();
      });
      menu.addItem(item);
      return item;
    }

    void run(Future<void> Function() act) => act().catchError((Object e) => app.nav.say(plain(e)));

    final play = add('Play', () => run(player.toggle));
    final next = add('Next', () => run(player.next));
    final previous = add('Previous', () => run(player.previous));
    menu.addSeparator();
    if (tray) add('Show SoundLounge', _show);
    final size = add('Full screen', _toggleFromMenu);
    final onTop = add('Always on top', _toggleOnTop, check: true);
    if (!tray) add('Minimise', minimise);
    menu.addSeparator();
    add('Quit', quit);

    void refresh() {
      final s = player.state.value, loaded = s.current != null;
      play
        ..label = s.status == PlayerStatus.playing ? 'Pause' : 'Play'
        ..isEnabled = loaded;
      next.isEnabled = loaded;
      previous.isEnabled = loaded;
      size.label = _big.value ? 'Pocket size' : 'Full screen';
      onTop.state = _onTop ? native.MenuItemState.checked : native.MenuItemState.unchecked;
    }

    refresh();
    _refreshMenus.add(refresh);
    return menu;
  }
}
