/// The app as an object on the desktop: where it lies, dragging, tray. Windows and macOS only.
/// What it looks like without its frame is up to windows/runner/device_frame.cpp and
/// macos/Runner/MainFlutterWindow.swift, which also know the smallest size.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse, AppExitType;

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
    final size = Size(max(r.width * fit, 260), max(r.height * fit, 400));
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

/// Whether closing the window should leave the music on. YouTube's player stops when it is hidden.
bool keepsPlaying(PlayerSnapshot s) =>
    (s.status == PlayerStatus.playing || s.status == PlayerStatus.loading) && !(s.current?.isYouTube ?? false);

/// Version 2.1 started much larger and remembered that as 'windowPlace', which is left alone.
const _placeKey = 'windowSpot';

class DesktopWindow implements Housing {
  DesktopWindow(this._window) {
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

  /// Where the window goes back to after [enlarge].
  Rect? _before;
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
      _window.isAlwaysOnTop = app.library.setting('onTop', false);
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
        _place?.cancel();
        _place = Timer(const Duration(milliseconds: 600), _savePlace);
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

  void _savePlace() {
    final app = _app;
    if (app == null || _before != null || !_window.isVisible || _window.isMinimized) return;
    final r = _window.bounds;
    final place = [r.x, r.y, r.width, r.height].map((v) => v.toStringAsFixed(1)).join(',');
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
    _tray?.dispose();
    _tray = null;
    _window.hide();
  }

  void _quit() {
    _leave();
    unawaited(ServicesBinding.instance.exitApplication(AppExitType.cancelable));
  }

  void _toggleOnTop() {
    _window.isAlwaysOnTop = !_window.isAlwaysOnTop;
    _app?.library.setSetting('onTop', _window.isAlwaysOnTop).ignore();
    _refresh();
  }

  @override
  void drag() => _window.startDragging();

  @override
  void minimise() => _window.minimize();

  @override
  void close() => _window.close();

  @override
  void enlarge(Size least) {
    if (_before != null) return;
    final b = _window.bounds, now = Rect.fromLTWH(b.x, b.y, b.width, b.height), screens = _screens();
    if (screens.isEmpty) return;
    final screen = screens.firstWhere((s) => s.contains(now.center), orElse: () => screens.first);
    final room = roomFor(now, least, screen);
    if (room.size == now.size) return;
    _before = now;
    _moveTo(room);
  }

  @override
  void shrinkBack() {
    final before = _before;
    if (before == null) return;
    _before = null;
    _moveTo(before);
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
    final onTop = add('Always on top', _toggleOnTop, check: true);
    if (!tray) add('Minimise', minimise);
    menu.addSeparator();
    add('Quit', _quit);

    void refresh() {
      final s = player.state.value, loaded = s.current != null;
      play
        ..label = s.status == PlayerStatus.playing ? 'Pause' : 'Play'
        ..isEnabled = loaded;
      next.isEnabled = loaded;
      previous.isEnabled = loaded;
      onTop.state = _window.isAlwaysOnTop ? native.MenuItemState.checked : native.MenuItemState.unchecked;
    }

    refresh();
    _refreshMenus.add(refresh);
    return menu;
  }
}
