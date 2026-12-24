/// A page for typing one thing. Closes with the text, or with nothing when cancelled.
library;

import 'package:flutter/widgets.dart';

import '../device/pixel_field.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import 'app.dart';

class TextEntry extends StatefulWidget {
  const TextEntry({
    super.key,
    required this.hint,
    this.help,
    this.initial = '',
    this.maxLength = 60,
    this.lines = 1,
    this.done = 'Done',
    this.allowEmpty = false,
    this.check,
  });
  final String hint, initial, done;
  final String? help;
  final int maxLength, lines;
  final bool allowEmpty;

  /// Does the work before closing. Throwing keeps the page open and shows why.
  final Future<void> Function(String text)? check;

  static Future<String?> open(App app, String title, TextEntry entry) => app.nav.push<String>(title, (_) => entry);

  @override
  State<TextEntry> createState() => _TextEntryState();
}

class _TextEntryState extends State<TextEntry> {
  late final _text = TextEditingController(text: widget.initial);
  final _focus = FocusNode();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // After the page has slid in, so the keyboard does not fight the movement.
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  Future<void> _done() async {
    final app = AppScope.of(context), text = _text.text.trim();
    if (_busy) return;
    if (text.isEmpty && !widget.allowEmpty) {
      setState(() => _error = 'Type something first.');
      _focus.requestFocus();
      return;
    }
    if (widget.check case final check?) {
      setState(() => _busy = true);
      try {
        await check(text);
      } catch (e) {
        if (mounted) {
          setState(() {
            _error = plain(e);
            _busy = false;
          });
        }
        return;
      }
      if (!mounted) return;
    }
    app.nav.pop(text);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context);
    return WheelList(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PixelField(
            controller: _text,
            focus: _focus,
            hint: widget.hint,
            maxLength: widget.maxLength,
            lines: widget.lines,
            reading: widget.lines > 1,
            onSubmitted: (_) => _done(),
          ),
          if (_error ?? widget.help case final s?)
            Padding(padding: const EdgeInsets.only(top: 10), child: Text(s, style: readingText(skin.ink))),
        ]),
      ),
      rows: [
        WheelRow(_busy ? 'One moment' : widget.done, onSelect: _done),
        WheelRow('Paste', onSelect: () async {
          final s = await app.system.paste();
          if (!mounted) return;
          if (s == null || s.trim().isEmpty) return app.nav.say('There is no text to paste.');
          final cut = s.trim().characters.take(widget.maxLength).toString();
          _text.value = TextEditingValue(text: cut, selection: TextSelection.collapsed(offset: cut.length));
          setState(() => _error = null);
        }),
        WheelRow('Clear', onSelect: () {
          _text.clear();
          _focus.requestFocus();
        }),
      ],
    );
  }
}
