/// A text field for the dot screen: ruled box, block caret, the real keyboard.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'skin.dart';

class PixelField extends StatefulWidget {
  const PixelField({
    super.key,
    required this.controller,
    required this.focus,
    required this.hint,
    required this.onSubmitted,
    this.maxLength = 500,
    this.lines = 1,
    this.search = false,
    this.leading,
    this.reading = false,
  });
  final TextEditingController controller;
  final FocusNode focus;
  final String hint;
  final ValueChanged<String> onSubmitted;
  final int maxLength, lines;
  final bool search, reading;
  final Widget? leading;
  @override
  State<PixelField> createState() => _PixelFieldState();
}

class _PixelFieldState extends State<PixelField> implements TextSelectionGestureDetectorBuilderDelegate {
  @override
  final GlobalKey<EditableTextState> editableTextKey = GlobalKey();
  @override
  bool get forcePressEnabled => false;
  @override
  bool get selectionEnabled => true;
  late final _gestures = TextSelectionGestureDetectorBuilder(delegate: this);

  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    final style = widget.reading ? readingText(skin.ink, size: 16) : pixelText(skin.ink, 21, height: 1.2);
    return AnimatedBuilder(
      animation: Listenable.merge([widget.focus, widget.controller]),
      builder: (context, _) => Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: skin.bg,
          border: Border.all(color: widget.focus.hasFocus ? skin.ink : skin.tones[2], width: widget.focus.hasFocus ? 3 : 2),
        ),
        child: Row(crossAxisAlignment: widget.lines == 1 ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
          if (widget.leading case final l?) Padding(padding: const EdgeInsets.only(right: 10), child: l),
          Expanded(
            child: Stack(children: [
              if (widget.controller.text.isEmpty)
                IgnorePointer(
                  child: ExcludeSemantics(
                    child: Text(widget.hint,
                        style: style.copyWith(color: skin.soft), maxLines: widget.lines, overflow: TextOverflow.ellipsis),
                  ),
                ),
              Semantics(
                label: widget.hint,
                child: _gestures.buildGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  child: EditableText(
                    key: editableTextKey,
                    controller: widget.controller,
                    focusNode: widget.focus,
                    style: style,
                    cursorColor: skin.ink,
                    backgroundCursorColor: skin.tones[1],
                    cursorWidth: 3,
                    cursorOpacityAnimates: false,
                    selectionColor: skin.tones[1],
                    maxLines: widget.lines,
                    keyboardType: widget.lines > 1 ? TextInputType.multiline : TextInputType.text,
                    keyboardAppearance: skin.bg.computeLuminance() > 0.5 ? Brightness.light : Brightness.dark,
                    textInputAction: widget.search ? TextInputAction.search : TextInputAction.done,
                    textCapitalization: TextCapitalization.sentences,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(widget.maxLength),
                      if (widget.lines == 1) FilteringTextInputFormatter.singleLineFormatter,
                    ],
                    rendererIgnoresPointer: true,
                    onSubmitted: widget.onSubmitted,
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
