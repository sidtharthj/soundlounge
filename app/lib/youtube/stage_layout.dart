/// Finds a place for YouTube's picture on the dot screen and keeps it there.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/contracts.dart';
import '../core/models.dart';
import '../device/device_nav.dart';
import '../device/skin.dart';
import 'youtube_stage.dart';

/// How much of Now playing is left below the picture.
enum StageRoom {
  /// Title, artist, progress and times.
  full(12, 135),

  /// One line for the title, and the progress bar.
  tight(4, 88),

  /// The title only. YouTube's own bar shows the progress.
  title(2, 49),

  /// A small window: nothing but the picture. The title is in the status strip.
  bare(0, 0);

  const StageRoom(this.above, this.below);

  /// Space over the picture, in screen units.
  final double above;

  /// Everything but the picture, at normal text size.
  final double below;
}

/// Where the framed picture goes, from the screen's top left corner.
typedef StageSpot = ({Rect frame, bool docked, StageRoom room});

/// YouTube's rule is 200. The frame around it is ours.
const stageMin = 200.0, stageFrame = 5.0;

double _least(double shrink) => (stageMin / shrink).ceilToDouble() + 2 * stageFrame;

/// The height the dot screen needs on Now playing for the smallest picture, in its own units.
double stageLeastHeight({required double strip, required double shrink}) {
  final least = _least(shrink);
  // Above 400 the screen enlarges its strip along with everything else.
  return math.max(strip + least, least / (1 - strip / 400)).ceilToDouble();
}

/// Null when there is no room for a picture of the size YouTube asks for. Pure, so tests can check it.
/// [scale] is how much the dot screen is enlarged, [strip] the height of the status strip in its units,
/// and [shrink] how much the whole device is reduced to fit a small window.
StageSpot? stageSpot(
  Size screen, {
  required double scale,
  required double strip,
  required TextScaler text,
  required bool nowPlaying,
  double shrink = 1,
}) {
  final least = _least(shrink);
  final area = screen.height - strip * scale;
  final grow = text.scale(20) / 20;
  double shaped(double width, double most) =>
      ((width - 2 * stageFrame) * 9 / 16 + 2 * stageFrame).clamp(least, most).floorToDouble();
  if (nowPlaying) {
    for (final room in StageRoom.values) {
      // The title alone is no taller than its buttons, whatever the text size.
      final most = area - room.below * (room == StageRoom.title ? 1 : grow) * scale;
      // The volume bar keeps its place to the right. A bare picture is as wide as it can be, which leaves
      // the least black above and below a film.
      final bare = room == StageRoom.bare, left = bare ? 4 * scale : 14 * scale;
      final width = bare ? screen.width - 2 * left : screen.width - 68 * scale;
      if (most < least || width < least) continue;
      return (
        frame: Rect.fromLTWH(left, (strip + room.above) * scale, width.floorToDouble(), shaped(width, most)),
        docked: false,
        room: room,
      );
    }
    return null;
  }
  // Three rows of the list stay in view.
  final most = area - 3 * math.max(44.0, text.scale(21) * 1.15 + 18) * scale;
  if (most < least || screen.width < least) return null;
  final height = shaped(screen.width, math.max(least, math.min(most, screen.height * 0.45)));
  return (
    frame: Rect.fromLTWH(0, screen.height - height, screen.width, height),
    docked: true,
    room: StageRoom.full,
  );
}

/// Whether YouTube's picture has a song to show.
bool stageShowing(YouTubeStage? stage, Player player) =>
    (stage?.active.value ?? false) && (player.state.value.current?.isYouTube ?? false);

/// Tells Now playing how much height the picture takes, in screen units.
class StageScope extends InheritedWidget {
  const StageScope({super.key, required this.spot, required this.height, required super.child});
  final StageSpot? spot;
  final double height;
  static StageScope? of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<StageScope>();
  @override
  bool updateShouldNotify(StageScope old) => old.spot != spot || old.height != height;
}

/// The picture in its bezel. Tells the player whether it can be seen, and says so when it cannot.
class StageView extends StatefulWidget {
  const StageView({super.key, required this.stage, required this.spot, required this.player, required this.nav});
  final YouTubeStage stage;
  final StageSpot? spot;
  final Player player;
  final DeviceNav nav;
  @override
  State<StageView> createState() => _StageViewState();
}

class _StageViewState extends State<StageView> with WidgetsBindingObserver {
  final _box = GlobalKey();
  bool _shown = false;
  bool _checking = false;
  bool _wasOn = false;

  /// The song that stopped only because its picture went out of view. It goes on once that is back.
  Track? _held;

  bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  bool get _on => switch (widget.player.state.value.status) {
        PlayerStatus.playing || PlayerStatus.loading => true,
        _ => false,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.player.state.addListener(_onPlayer);
    _wasOn = _on;
    // The song was chosen before this was here to hear of it.
    if (_on && widget.spot == null) _check(asked: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // No more frames come once the window is hidden, so this cannot wait for one.
    if (_inFront) {
      setState(() {});
    } else {
      widget.stage.visible = _shown = false;
    }
  }

  /// The system keyboard may slide over the picture.
  @override
  void didChangeMetrics() => _check();

  void _onPlayer() {
    final on = _on;
    if (on && !_wasOn) _check(asked: true);
    _wasOn = on;
  }

  void _check({bool asked = false}) {
    if (_checking && !asked) return;
    _checking = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _checking = false;
        if (!mounted) return;
        final shown = widget.spot != null && _inFront && _clearOfKeyboard();
        // When just asked for, the player has paused itself again by now.
        if (!shown && _inFront && (asked || _on && _shown)) {
          widget.nav.say(widget.nav.top.name == 'now'
              ? 'YouTube needs a larger window to play.'
              : 'YouTube pauses when its picture is hidden.');
        }
        final back = shown && !_shown, now = widget.player.state.value;
        if (!shown && _inFront && (asked || _on)) _held = now.current;
        _shown = shown;
        widget.stage.visible = shown;
        if (!back) return;
        final held = _held;
        _held = null;
        if (held != null && held == now.current && now.status == PlayerStatus.paused) widget.player.toggle().ignore();
      })
      ..scheduleFrame();
  }

  bool _clearOfKeyboard() {
    final view = View.of(context), box = _box.currentContext?.findRenderObject();
    if (view.viewInsets.bottom == 0) return true;
    if (box is! RenderBox || !box.hasSize) return false;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy * view.devicePixelRatio;
    return bottom <= view.physicalSize.height - view.viewInsets.bottom;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.player.state.removeListener(_onPlayer);
    final stage = widget.stage;
    WidgetsBinding.instance.addPostFrameCallback((_) => stage.visible = false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _check();
    final spot = widget.spot;
    if (spot == null) return const SizedBox();
    final skin = SkinScope.of(context);
    // Black glass, as around the screen itself.
    final edge = mix(skin.shellShadow, const Color(0xFF101114), 0.86);
    return Semantics(
      container: true,
      label: 'YouTube player',
      child: Container(
        key: _box,
        padding: EdgeInsets.fromLTRB(stageFrame, spot.docked ? stageFrame - 2 : stageFrame, stageFrame, stageFrame),
        decoration: BoxDecoration(
          color: edge,
          border: spot.docked ? Border(top: BorderSide(color: skin.ink, width: 2)) : null,
          borderRadius: spot.docked ? null : BorderRadius.circular(4),
        ),
        // Keys go back to the device as soon as something else is touched.
        child: TapRegion(
          onTapOutside: (_) {
            if (FocusScope.of(context).focusedChild?.context?.findAncestorStateOfType<_StageViewState>() == this) {
              FocusScope.of(context).focusedChild?.unfocus();
            }
          },
          child: widget.stage.build(context),
        ),
      ),
    );
  }
}
