/// One line of text that travels sideways in small steps when it does not fit.
library;

import 'package:flutter/widgets.dart';

class Marquee extends StatefulWidget {
  const Marquee(this.text, {super.key, required this.style, this.run = true});
  final String text;
  final TextStyle style;

  /// False cuts the text with an ellipsis instead of moving it.
  final bool run;
  @override
  State<Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<Marquee> with SingleTickerProviderStateMixin {
  static const _gap = 40.0, _speed = 34.0, _rest = 1.6;
  late final AnimationController _c = AnimationController(vsync: this);
  double _loop = 0;

  void _run(double loop) {
    if (loop == _loop) return;
    _loop = loop;
    if (loop == 0) {
      _c.stop();
      _c.value = 0;
    } else {
      _c.duration = Duration(milliseconds: ((loop / _speed + _rest) * 1000).round());
      _c.forward(from: 0);
      _c.repeat();
    }
  }

  @override
  void didUpdateWidget(Marquee old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _loop = 0;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final still = !widget.run || MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(builder: (context, box) {
      final p = TextPainter(
        text: TextSpan(text: widget.text, style: widget.style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final size = p.size;
      p.dispose();
      if (still || size.width <= box.maxWidth) {
        _run(0);
        return Text(widget.text, style: widget.style, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false);
      }
      final loop = size.width + _gap;
      _run(loop);
      final line = Text(widget.text, style: widget.style, maxLines: 1, softWrap: false);
      return Semantics(
        label: widget.text,
        excludeSemantics: true,
        child: SizedBox(
          height: size.height,
          width: box.maxWidth,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              child: AnimatedBuilder(
                animation: _c,
                builder: (context, child) {
                  final seconds = _c.value * (loop / _speed + _rest) - _rest;
                  final dx = seconds <= 0 ? 0.0 : (seconds * _speed / 2).floorToDouble() * 2;
                  return Transform.translate(offset: Offset(-dx, 0), child: child);
                },
                child: RepaintBoundary(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [line, const SizedBox(width: _gap), line]),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
