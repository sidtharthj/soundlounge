/// A list driven by the wheel. The selected row is inverted; everything is also tappable.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'device_nav.dart';
import 'marquee.dart';
import 'pixel.dart';
import 'skin.dart';
import 'wheel_input.dart';
import 'wheel_math.dart';

class WheelRow {
  const WheelRow(
    this.label, {
    this.sub,
    this.detail,
    this.glyph,
    this.swatch,
    this.playing = false,
    this.chevron = false,
    this.quiet = false,
    this.onSelect,
    this.onMore,
    this.semantics,
  });

  final String label;

  /// Second line, in the reading face.
  final String? sub;

  /// Right-hand value.
  final String? detail;
  final Glyph? glyph;

  /// Tape label colour shown before the text.
  final Color? swatch;

  /// Shows the accent marker.
  final bool playing;

  /// Opens another list.
  final bool chevron;

  /// Label in the reading face, for choices that are sentences.
  final bool quiet;
  final VoidCallback? onSelect;

  /// Hold the centre button, press and hold the row, or right-click it.
  final VoidCallback? onMore;
  final String? semantics;
}

/// Lets rows pass mouse-wheel movement to the device wheel.
class WheelInputScope extends InheritedWidget {
  const WheelInputScope({super.key, required this.input, required super.child});
  final WheelInput input;
  static WheelInput? maybeOf(BuildContext c) => c.getInheritedWidgetOfExactType<WheelInputScope>()?.input;
  @override
  bool updateShouldNotify(WheelInputScope oldWidget) => oldWidget.input != input;
}

/// From this width on, a row puts its second line beside the first.
const wideRows = 520.0;

class WheelList extends StatefulWidget {
  const WheelList({
    super.key,
    required this.rows,
    this.header,
    this.initial = 0,
    this.onSelected,
    this.onTurn,
    this.onMenu,
    this.back = true,
  });

  final List<WheelRow> rows;

  /// Scrolls with the rows, above the first one.
  final Widget? header;
  final int initial;
  final ValueChanged<int>? onSelected;

  /// Return true to use the turn yourself.
  final bool Function(WheelTurn turn)? onTurn;
  final bool Function()? onMenu;

  /// Ends with a row that goes back, on every page but the first. Not where another row says the same.
  final bool back;
  @override
  State<WheelList> createState() => WheelListState();
}

class WheelListState extends State<WheelList> {
  final _scroll = ScrollController();
  int _at = 0;
  bool _placed = false;
  WheelPort? _port;
  List<double> _tops = const [0];

  int get selected => _at;

  /// Those of the page and, below them, the way back.
  late List<WheelRow> _rows = widget.rows;
  void _join() {
    final nav = WheelInputScope.maybeOf(context)?.nav;
    final back = widget.back && nav != null && nav.pages.first != PageScope.of(context).page;
    _rows = back ? [...widget.rows, WheelRow('Back', glyph: Glyph.back, onSelect: () => _menu() ? null : nav.pop())] : widget.rows;
  }

  int _clamp(int i) => _rows.isEmpty ? 0 : i.clamp(0, _rows.length - 1);

  void select(int i, {bool reveal = true}) {
    i = _clamp(i);
    if (i != _at) {
      setState(() => _at = i);
      widget.onSelected?.call(i);
    }
    if (reveal) _reveal();
  }

  double _headerSize = 0;
  double get _headerHeight => widget.header == null ? 0 : _headerSize;

  void _reveal() {
    if (!_scroll.hasClients || _rows.isEmpty) return;
    final pos = _scroll.position;
    if (!pos.hasContentDimensions) return;
    final h = _headerHeight;
    final top = _at == 0 ? 0.0 : h + _tops[_at], bottom = h + _tops[_at + 1];
    var to = pos.pixels;
    if (bottom > to + pos.viewportDimension) to = bottom - pos.viewportDimension;
    // When the header alone fills the screen, the row matters more than the top of the header.
    if (top < to) to = _at == 0 ? math.max(0, bottom - pos.viewportDimension) : top;
    if (to > pos.pixels && _at > 0) to = _rowTopFrom(to.toDouble());
    if (to != pos.pixels) _scroll.jumpTo(to.toDouble());
  }

  /// The first row edge at or below [y], so the top row is never cut through its text.
  double _rowTopFrom(double y) {
    final h = _headerHeight;
    if (y <= 0) return 0;
    for (final t in _tops) {
      if (h + t >= y - 0.5) return h + t;
    }
    return y;
  }

  /// Blank space after the last row that lets the final page start on a row edge too.
  double _tail(double viewport) {
    final all = _headerHeight + _tops.last;
    if (all <= viewport) return 0;
    return math.max(0, _rowTopFrom(all - viewport) + viewport - all);
  }

  /// Where whole rows end on screen, or null when nothing is cut.
  double? _cut() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return null;
    final p = _scroll.position;
    if (p.isScrollingNotifier.value) return null;
    final h = _headerHeight - p.pixels, view = p.viewportDimension;
    for (var i = 0; i + 1 < _tops.length; i++) {
      final top = h + _tops[i], bottom = h + _tops[i + 1];
      if (top < view && bottom > view + 0.5) return i > 0 || top > 0 ? top : null;
    }
    return null;
  }

  /// After a drag, settle on the nearest row edge.
  bool _settle(ScrollEndNotification n) {
    if (n.dragDetails == null && !_dragged) return false;
    _dragged = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final y = _scroll.offset, h = _headerHeight;
      var best = 0.0;
      for (final t in _tops) {
        if ((h + t - y).abs() < (best - y).abs()) best = h + t;
      }
      _scroll.jumpTo(best.clamp(0, _scroll.position.maxScrollExtent));
      setState(() {});
    });
    return false;
  }

  bool _dragged = false;

  void _turn(WheelTurn t) {
    if (widget.onTurn?.call(t) ?? false) return;
    if (_rows.isEmpty) return;
    var from = _at;
    if (_scroll.hasClients && _scroll.position.hasContentDimensions) {
      // After a drag the selection may be out of sight. Pick it up again at the edge of what is visible.
      final h = _headerHeight, a = _scroll.offset - h, b = a + _scroll.position.viewportDimension;
      if (_tops[from + 1] <= a || _tops[from] >= b) {
        final down = t.detents > 0;
        from = down
            ? _tops.indexWhere((y) => y >= a - 1) - 1
            : _tops.lastIndexWhere((y) => y <= b + 1);
        from = _clamp(from);
      }
    }
    select(from + t.rows(_rows.length));
  }

  void _select() {
    if (_rows.isEmpty) return;
    _rows[_at].onSelect?.call();
  }

  void _hold() {
    if (_rows.isEmpty) return;
    final r = _rows[_at];
    (r.onMore ?? r.onSelect)?.call();
  }

  bool _options() {
    final more = _rows.isEmpty ? null : _rows[_at].onMore;
    more?.call();
    return more != null;
  }

  bool _menu() => widget.onMenu?.call() ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _join();
    if (!_placed) _at = _clamp(widget.initial);
    _placed = true;
    _port = PageScope.of(context).page.port
      ..onTurn = _turn
      ..onSelect = _select
      ..onHold = _hold
      ..onOptions = _options
      ..onMenu = _menu;
    if (_at > 0) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _reveal() : null);
  }

  @override
  void didUpdateWidget(WheelList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _join();
    _at = _clamp(_at);
  }

  @override
  void dispose() {
    final p = _port;
    // A replacement list may already have taken over.
    if (p != null && p.onTurn == _turn) {
      p
        ..onTurn = null
        ..onSelect = null
        ..onHold = null
        ..onOptions = null
        ..onMenu = null;
    }
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _list);

  BoxConstraints? _box;

  /// The display has another size, as when the player turns into the stereo and back. Keeps the same row at
  /// the top, and the selected one in sight if it was.
  void _refit(List<double> tops, double viewport) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions || tops.length != _tops.length || tops.length < 2) return;
    final p = _scroll.position, h = _headerHeight, y = p.pixels - h;
    final seen = _tops[_at + 1] > y && _tops[_at] < y + p.viewportDimension;
    if (y > -0.5) {
      final first = math.max(0, _tops.lastIndexWhere((t) => t <= y + 0.5));
      var to = tops[first];
      if (seen && tops[_at + 1] > to + viewport) to = tops.firstWhere((t) => t >= tops[_at + 1] - viewport - 0.5);
      // Before the rows are placed, so that not one frame is wrong.
      p.correctPixels(h + (seen ? math.min(to, tops[_at]) : to));
    }
    if (seen) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _reveal() : null);
  }

  Widget _list(BuildContext context, BoxConstraints box) {
    final skin = SkinScope.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final wide = box.maxWidth >= wideRows;
    final one = math.max(44.0, scaler.scale(21) * 1.15 + 18).roundToDouble();
    final two = math.max(56.0, scaler.scale(20) * 1.15 + scaler.scale(14.5) * 1.3 + 14).roundToDouble();
    final rows = _rows;
    final tops = List<double>.filled(rows.length + 1, 0);
    for (var i = 0; i < rows.length; i++) {
      tops[i + 1] = tops[i] + (rows[i].sub == null || wide ? one : two);
    }
    if (_box != box) _refit(tops, box.maxHeight);
    _box = box;
    _tops = tops;
    return Stack(children: [
      Positioned.fill(
        child: ScrollConfiguration(
          behavior: const _TouchScroll(),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is ScrollStartNotification) _dragged = n.dragDetails != null;
              return n is ScrollEndNotification && _settle(n);
            },
            child: CustomScrollView(
              controller: _scroll,
              physics: const ClampingScrollPhysics(),
              slivers: [
                if (widget.header != null)
                  SliverToBoxAdapter(child: _wheelArea(_Measured(onHeight: (h) => _headerSize = h, child: widget.header!))),
                SliverVariedExtentList(
                  itemExtentBuilder: (i, _) => i < rows.length ? tops[i + 1] - tops[i] : null,
                  delegate: SliverChildBuilderDelegate(
                    childCount: rows.length,
                    (context, i) => _wheelArea(_Row(
                      row: rows[i],
                      selected: i == _at,
                      width: box.maxWidth,
                      skin: skin,
                      onTap: () {
                        // Rows hidden at the bottom edge cannot be pressed by accident.
                        final cut = _cut();
                        if (cut != null && _headerHeight + _tops[i] - _scroll.offset >= cut - 0.5) return;
                        select(i);
                        final act = rows[i].onSelect;
                        if (act == null) return;
                        WheelInputScope.maybeOf(context)?.feedback.press();
                        act();
                      },
                      onMore: rows[i].onMore == null
                          ? null
                          : () {
                              select(i);
                              rows[i].onMore!();
                            },
                    )),
                  ),
                ),
                SliverLayoutBuilder(builder: (_, _) => SliverToBoxAdapter(child: SizedBox(height: _tail(box.maxHeight)))),
              ],
            ),
          ),
        ),
      ),
      Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _CutPainter(_scroll, _cut, skin.bg)))),
      Positioned(
        right: 0,
        top: 0,
        bottom: 0,
        width: 6,
        child: IgnorePointer(child: CustomPaint(painter: _BarPainter(_scroll, skin))),
      ),
    ]);
  }

  /// The mouse wheel turns the device wheel rather than scrolling the list behind its back.
  Widget _wheelArea(Widget child) => Listener(
        onPointerSignal: (e) {
          final input = WheelInputScope.maybeOf(context);
          if (e is! PointerScrollEvent || input == null) return;
          GestureBinding.instance.pointerSignalResolver
              .register(e, (e) => input.scroll((e as PointerScrollEvent).scrollDelta.dy));
        },
        child: child,
      );
}

/// Reports its height during layout, before the rows below it are placed.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});
  final ValueChanged<double> onHeight;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasured(onHeight);
  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) => renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);
  ValueChanged<double> onHeight;
  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}

class _TouchScroll extends ScrollBehavior {
  const _TouchScroll();
  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

/// Blanks the strip where a row would be sliced by the bottom of the screen.
class _CutPainter extends CustomPainter {
  _CutPainter(ScrollController scroll, this.cut, this.bg) : super(repaint: scroll);
  final double? Function() cut;
  final Color bg;
  @override
  void paint(Canvas canvas, Size size) {
    // A dot further than the edge, which may lie between two pixels.
    if (cut() case final y?) canvas.drawRect(Rect.fromLTRB(0, y, size.width, size.height + 1), Paint()..color = bg);
  }

  @override
  bool shouldRepaint(_CutPainter o) => true;
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.scroll, this.skin) : super(repaint: scroll);
  final ScrollController scroll;
  final Skin skin;
  @override
  void paint(Canvas canvas, Size size) {
    if (!scroll.hasClients || !scroll.position.hasContentDimensions) return;
    final p = scroll.position, all = p.maxScrollExtent + p.viewportDimension;
    if (p.maxScrollExtent <= 0) return;
    final h = math.max(20.0, size.height * p.viewportDimension / all);
    final y = (size.height - h) * (p.pixels / p.maxScrollExtent).clamp(0, 1);
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(Offset.zero & size, paint..color = skin.bg);
    canvas.drawRect(Rect.fromLTWH(2, 0, 2, size.height), paint..color = skin.tones[1]);
    // Four-dot steps.
    canvas.drawRect(Rect.fromLTWH(1, (y / 4).round() * 4, 4, h), paint..color = skin.ink);
  }

  @override
  bool shouldRepaint(_BarPainter o) => true;
}

class _Row extends StatelessWidget {
  const _Row(
      {required this.row, required this.selected, required this.width, required this.skin, required this.onTap, this.onMore});
  final WheelRow row;
  final bool selected;
  final double width;
  final Skin skin;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? skin.bg : skin.ink;
    final soft = selected ? skin.bg : skin.soft;
    final r = row, wide = width >= wideRows;
    // Silver on silver could not be seen.
    final marker = selected && contrast(skin.accent, skin.ink) < 1.6 ? skin.bg : skin.accent;
    final label = Marquee(r.label,
        style: r.quiet ? readingText(ink, size: 16, height: 1.15) : pixelText(ink, r.sub == null || wide ? 21 : 20),
        run: selected);
    return Semantics(
      button: r.onSelect != null,
      selected: selected,
      label: r.semantics ?? [r.label, ?r.sub, ?r.detail].join(', '),
      onTap: onTap,
      onLongPress: onMore,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        onLongPress: onMore,
        onSecondaryTap: onMore,
        child: ColoredBox(
          color: selected ? skin.ink : skin.bg,
          child: Padding(
            padding: const EdgeInsets.only(left: 14, right: 14),
            child: Row(children: [
              if (r.playing)
                Padding(padding: const EdgeInsets.only(right: 10), child: PixelIcon(Glyph.play, color: marker))
              else if (r.glyph case final g?)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: SizedBox(width: 20, child: Center(child: PixelIcon(g, color: ink))),
                ),
              if (r.swatch case final c?)
                Container(width: 10, height: 24, margin: const EdgeInsets.only(right: 12), color: c),
              if (wide) ...[
                Expanded(child: label),
                // Counted from the right, so that it lines up from row to row whatever stands before the title.
                if (r.sub case final s?)
                  Padding(
                    padding: const EdgeInsets.only(left: 18),
                    child: SizedBox(
                      width: width * 0.27,
                      child: Text(s, style: readingText(soft, size: 16.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
              ] else
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label,
                      if (r.sub case final s?)
                        Text(s, style: readingText(soft, size: 14.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              if (r.detail case final d?)
                ConstrainedBox(
                  constraints: BoxConstraints(
                      minWidth: wide && r.sub != null ? MediaQuery.textScalerOf(context).scale(64) : 0,
                      maxWidth: wide ? width * 0.36 : 150),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: Text(d,
                        style: pixelText(soft, 18), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right),
                  ),
                ),
              if (!selected && wide && onMore != null)
                const SizedBox(width: 44)
              else if (selected && onMore != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onMore,
                  child: SizedBox(
                      width: 44, height: double.infinity, child: Align(alignment: Alignment.centerRight, child: PixelIcon(Glyph.more, color: ink))),
                )
              else if (r.chevron)
                Padding(padding: const EdgeInsets.only(left: 12), child: PixelIcon(Glyph.chevron, color: ink)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Longer lines are hard to follow.
const readingWidth = 580.0;

/// Title, a sentence and an optional picture, used above the ways forward in empty and error states.
class MessagePanel extends StatelessWidget {
  const MessagePanel({super.key, this.glyph, required this.title, required this.text, this.busy = false});
  final Glyph? glyph;
  final String title, text;
  final bool busy;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (busy)
          const Padding(padding: EdgeInsets.only(bottom: 14), child: BusyBlocks())
        else if (glyph case final g?)
          Padding(padding: const EdgeInsets.only(bottom: 14), child: PixelIcon(g, color: skin.ink, dot: 4)),
        Text(title, style: pixelText(skin.ink, 24, weight: 600)),
        if (text.isNotEmpty) ...[
          const SizedBox(height: 6),
          ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: readingWidth), child: Text(text, style: readingText(skin.ink, size: 15.5))),
        ],
      ]),
    );
  }
}

/// Waiting: a short bar with one lit block going along it.
class BusyBlocks extends StatefulWidget {
  const BusyBlocks({super.key, this.count = 8});
  final int count;
  @override
  State<BusyBlocks> createState() => _BusyBlocksState();
}

class _BusyBlocksState extends State<BusyBlocks> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _c.stop() : _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(size: Size(widget.count * 14.0 - 4, 12), painter: _BusyPainter(_c, widget.count, SkinScope.of(context))),
      );
}

class _BusyPainter extends CustomPainter {
  _BusyPainter(this.t, this.n, this.skin) : super(repaint: t);
  final Animation<double> t;
  final int n;
  final Skin skin;
  @override
  void paint(Canvas canvas, Size size) {
    final at = (t.value * n).floor();
    final p = Paint()..isAntiAlias = false;
    for (var i = 0; i < n; i++) {
      final back = (at - i) % n;
      canvas.drawRect(Rect.fromLTWH(i * 14, 0, 10, 12), p..color = skin.tones[back == 0 ? 3 : (back == 1 ? 2 : 1)]);
    }
  }

  @override
  bool shouldRepaint(_BusyPainter o) => o.skin != skin;
}
