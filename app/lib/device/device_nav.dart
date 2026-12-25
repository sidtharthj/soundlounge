/// A small navigator for the dot screen. Pages stay alive underneath so lists keep their place.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'wheel_math.dart';

/// Where wheel input lands on one page. The visible screen fills in what it handles.
class WheelPort {
  void Function(WheelTurn turn)? onTurn;
  VoidCallback? onSelect;

  /// Centre button held down.
  VoidCallback? onHold;

  /// A key of its own for options. Returns false when there are none, so that it never does something else.
  bool Function()? onOptions;

  /// Return true to keep the page open, for example to cancel a move.
  bool Function()? onMenu;
}

class DevicePage {
  DevicePage(String title, this.builder, {this.name}) : title = ValueNotifier(title);
  final ValueNotifier<String> title;
  final WidgetBuilder builder;
  final String? name;
  final WheelPort port = WheelPort();
  final Key key = UniqueKey();
  final Completer<Object?> _done = Completer();
}

class PageScope extends InheritedWidget {
  const PageScope({super.key, required this.page, required this.active, required super.child});
  final DevicePage page;
  final bool active;
  static PageScope of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<PageScope>()!;
  @override
  bool updateShouldNotify(PageScope old) => old.page != page || old.active != active;
}

class DeviceNav extends ChangeNotifier {
  DeviceNav(String title, WidgetBuilder root) : _pages = [DevicePage(title, root)];

  final List<DevicePage> _pages;
  List<DevicePage> get pages => List.unmodifiable(_pages);
  DevicePage get top => _pages.last;
  bool get canPop => _pages.length > 1;

  /// The page sliding away after a pop or a push, and the direction of travel.
  DevicePage? leaving;
  bool forward = true;

  /// One line shown over the bottom of the screen for a moment.
  final ValueNotifier<String?> notice = ValueNotifier(null);
  Timer? _noticeTimer;

  /// A page with a [name] exists once: pushing it again moves it to the top. [fresh] closes everything
  /// but the first page underneath.
  Future<T?> push<T>(String title, WidgetBuilder builder, {String? name, bool fresh = false}) {
    final from = top;
    if (fresh) _pages.sublist(1).forEach(_drop);
    if (name != null) {
      if (top.name == name) return Future.value();
      _pages.where((p) => p.name == name).toList().forEach(_drop);
    }
    final page = DevicePage(title, builder, name: name);
    leaving = from;
    forward = true;
    _pages.add(page);
    _changed();
    return page._done.future.then((v) => v as T?);
  }

  void _drop(DevicePage p) {
    _pages.remove(p);
    if (!p._done.isCompleted) p._done.complete(null);
  }

  void pop([Object? result]) {
    if (!canPop) return;
    final page = _pages.removeLast();
    leaving = page;
    forward = false;
    _changed();
    page._done.complete(result);
  }

  void home() => backTo(_pages.first);

  /// Closes everything above [page].
  void backTo(DevicePage page) {
    if (page == top || !_pages.contains(page)) return;
    leaving = top;
    forward = false;
    while (top != page) {
      _drop(top);
    }
    _changed();
  }

  void _changed() {
    // Only a text field gives up the keyboard. Taking it from the device itself would leave the keys dead.
    final focus = FocusManager.instance.primaryFocus;
    if (focus is! FocusScopeNode) focus?.unfocus();
    notifyListeners();
  }

  void say(String text) {
    _noticeTimer?.cancel();
    notice.value = text;
    _noticeTimer = Timer(const Duration(milliseconds: 3200), () => notice.value = null);
  }

  void hush() {
    _noticeTimer?.cancel();
    notice.value = null;
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    notice.dispose();
    super.dispose();
  }
}

/// Moves in [count] jumps instead of gliding, like a slow screen redrawing.
class StepCurve extends Curve {
  const StepCurve(this.count);
  final int count;
  @override
  double transformInternal(double t) => (t * count).ceil() / count;
}

class DevicePages extends StatefulWidget {
  const DevicePages({super.key, required this.nav});
  final DeviceNav nav;
  @override
  State<DevicePages> createState() => _DevicePagesState();
}

class _DevicePagesState extends State<DevicePages> with SingleTickerProviderStateMixin {
  late final AnimationController _slide =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 160), value: 1)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed && widget.nav.leaving != null) {
            setState(() => widget.nav.leaving = null);
          }
        });
  late final Animation<double> _steps = CurvedAnimation(parent: _slide, curve: const StepCurve(6));

  @override
  void initState() {
    super.initState();
    widget.nav.addListener(_onNav);
  }

  void _onNav() {
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.nav.leaving = null;
      _slide.value = 1;
    } else {
      _slide.forward(from: 0);
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.nav.removeListener(_onNav);
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nav = widget.nav;
    final out = nav.leaving;
    final all = [...nav.pages, if (out != null && !nav.pages.contains(out)) out];
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final p in all)
            Offstage(
              key: p.key,
              offstage: p != nav.top && p != out,
              child: TickerMode(
                enabled: p == nav.top,
                child: ExcludeSemantics(
                  excluding: p != nav.top,
                  child: IgnorePointer(
                    ignoring: p != nav.top,
                    child: AnimatedBuilder(
                      animation: _steps,
                      builder: (context, child) {
                        final t = _steps.value, dir = nav.forward ? 1.0 : -1.0;
                        final dx = p == nav.top ? (1 - t) * dir : (p == out ? -t * dir : 0.0);
                        return FractionalTranslation(translation: Offset(dx, 0), child: child);
                      },
                      child: RepaintBoundary(
                        child: PageScope(page: p, active: p == nav.top, child: Builder(builder: p.builder)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
