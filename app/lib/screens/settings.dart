library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../desktop/desktop_window.dart';
import '../device/device_nav.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import '../stereo/stereo_scope.dart';
import 'app.dart';

const appVersion = '2.4.0';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), lib = app.library;
    void open(String title, Widget page) => app.nav.push<void>(title, (_) => page);
    WheelRow toggle(String label, String key, bool fallback) {
      final on = lib.setting(key, fallback);
      return WheelRow(label, detail: on ? 'On' : 'Off', onSelect: () => app.attempt(() => lib.setSetting(key, !on)));
    }

    return ListenableBuilder(
      listenable: lib,
      builder: (_, _) => WheelList(rows: [
        WheelRow('Color', detail: Skin.at(lib.setting('skin', 0)).name, chevron: true, onSelect: () => open('Color', const SkinScreen())),
        toggle('Click sound', 'click', false),
        toggle('Tape sounds', 'tapeSound', true),
        if (app.system.hasHaptics) toggle('Vibration', 'haptics', true),
        toggle('Pixel covers', 'pixelArt', true),
        WheelRow('Backup', chevron: true, onSelect: () => open('Backup', const BackupScreen())),
        WheelRow('Controls', chevron: true, onSelect: () => open('Controls', const ControlsScreen())),
        WheelRow('About', chevron: true, onSelect: () => open('About', const AboutScreen())),
      ]),
    );
  }
}

/// The device changes color while the wheel moves over the names. Going back undoes what was not selected.
class SkinScreen extends StatefulWidget {
  const SkinScreen({super.key});
  @override
  State<SkinScreen> createState() => _SkinScreenState();
}

class _SkinScreenState extends State<SkinScreen> {
  late App app;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    app = AppScope.of(context);
  }

  @override
  void dispose() {
    final app = this.app;
    WidgetsBinding.instance.addPostFrameCallback((_) => app.trySkin.value = null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = app.library.setting('skin', 0);
    return WheelList(
      initial: now,
      onSelected: (i) => app.trySkin.value = i,
      onMenu: () {
        app.trySkin.value = null;
        return false;
      },
      rows: [
        for (var i = 0; i < Skin.all.length; i++)
          WheelRow(Skin.all[i].name, swatch: Skin.all[i].shell, glyph: null, detail: i == now ? 'In use' : null, onSelect: () async {
            app.trySkin.value = i;
            // Stays here: the next one may look even better.
            if (await app.attempt(() => app.library.setSetting('skin', i)) && mounted) setState(() {});
          }),
      ],
    );
  }
}

class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    String two(int n) => n.toString().padLeft(2, '0');
    return WheelList(
      header: const MessagePanel(
        title: 'Keep a copy',
        text: 'A backup holds your likes, playlists, tapes, recent songs and settings. Music files and your YouTube account are not included.',
      ),
      rows: [
        WheelRow('Save a backup', onSelect: () => app.attempt(() async {
              final d = DateTime.now();
              final name = 'soundlounge-${d.year}-${two(d.month)}-${two(d.day)}.json';
              if (await app.system.saveText(name, app.library.exportBackup())) app.nav.say('Backup saved.');
            })),
        WheelRow('Load a backup', sub: 'Adds to what is here, removes nothing', onSelect: () => app.attempt(() async {
              final s = await app.system.pickText();
              if (s == null) return;
              final gone = await app.library.importBackup(s);
              app.nav.say(gone == 0
                  ? 'Backup loaded.'
                  : 'Backup loaded, without ${count(gone, 'song')} from services this app no longer has.');
            })),
      ],
    );
  }
}

class ControlsScreen extends StatelessWidget {
  const ControlsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final stereo = StereoScope.of(context);
    return PlainPage([
      if (stereo) ...const [
        ('Tuning', 'Turn it to move through a list and press it to select. Hold it on a song for more options.'),
        ('Volume', 'Turn it for louder and softer. Press it to mute, and again to go back.'),
        ('Scale', 'The needle is the place in the song. Press or drag anywhere on the scale to go there.'),
        ('Keys', 'The long row leads straight to a page. A light shows where you are or what is on.'),
      ] else ...const [
        ('Wheel', 'Turn to move through a list. On Now playing it sets the volume.'),
        ('Centre button',
            'Select. Hold it on a song for more options. On Now playing, press it to turn the wheel into a seek control.'),
        ('MENU', 'Go back. Hold it to go home.'),
      ],
      const ('Cover', 'Press and hold to see the original picture.'),
      (
        'Keyboard',
        'Up and down move through a list, enter selects, shift and enter opens options, escape goes back, space plays and '
            'pauses, left and right change song, plus and minus set the volume, slash opens search.'
            '${desktopHousing == null ? '' : ' F11 changes between pocket player and stereo.'}'
      ),
      (
        'Mouse',
        stereo
            ? 'The mouse wheel moves through the list, and over a knob it turns that knob. Right-click a song for options.'
            : 'The mouse wheel turns the wheel. Right-click a song for options.'
      ),
    ]);
  }
}

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return WheelList(
      header: const MessagePanel(
        glyph: Glyph.tape,
        title: 'SoundLounge Pocket',
        text: 'Version $appVersion. Free, and no account needed. Nothing you do here is sent to us.',
      ),
      rows: [
        WheelRow('Music credits', chevron: true, onSelect: () => app.nav.push<void>('Music credits', (_) => const CreditsScreen())),
        WheelRow('Software licences', chevron: true, onSelect: () => app.nav.push<void>('Licences', (_) => const LicencesScreen())),
      ],
    );
  }
}

class CreditsScreen extends StatelessWidget {
  const CreditsScreen({super.key});
  @override
  Widget build(BuildContext context) => PlainPage([
        ('Songs', 'Every song belongs to its artist. $optionsHint on a song and choose credit to see its page.'),
        ('YouTube', 'Songs play in YouTube\'s own player, under YouTube\'s terms of service. SoundLounge is not made or approved by YouTube.'),
        ('Typefaces', 'Pixelify Sans by Stefie Justprince and Atkinson Hyperlegible by the Braille Institute, both under the SIL Open Font License.'),
      ]);
}

/// Headed paragraphs. The wheel scrolls them.
class PlainPage extends StatelessWidget {
  const PlainPage(this.parts, {super.key});
  final List<(String, String)> parts;
  @override
  Widget build(BuildContext context) {
    final skin = SkinScope.of(context);
    return WheelScroll(children: [
      for (final (title, text) in parts)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: pixelText(skin.ink, 20, weight: 600)),
            const SizedBox(height: 2),
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: readingWidth), child: Text(text, style: readingText(skin.ink, size: 15.5))),
          ]),
        ),
    ]);
  }
}

/// Text that is longer than the screen, moved by the wheel.
class WheelScroll extends StatefulWidget {
  const WheelScroll({super.key, required this.children});
  final List<Widget> children;
  @override
  State<WheelScroll> createState() => _WheelScrollState();
}

class _WheelScrollState extends State<WheelScroll> {
  final _c = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    PageScope.of(context).page.port
      ..onTurn = (t) {
        if (_c.hasClients) _c.jumpTo((_c.offset + t.detents * 32).clamp(0, _c.position.maxScrollExtent));
      }
      ..onSelect = app.nav.pop;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
        controller: _c,
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
        physics: const ClampingScrollPhysics(),
        itemCount: widget.children.length + 1,
        itemBuilder: (context, i) => i < widget.children.length ? widget.children[i] : _back(context),
      );

  /// The centre button does the same, from anywhere on the page.
  Widget _back(BuildContext context) {
    final skin = SkinScope.of(context), nav = AppScope.of(context).nav;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: nav.pop,
        child: Container(
          color: skin.ink,
          constraints: const BoxConstraints(minHeight: 44),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            PixelIcon(Glyph.back, color: skin.bg),
            const SizedBox(width: 14),
            Text('Back', style: pixelText(skin.bg, 21)),
          ]),
        ),
      ),
    );
  }
}

class LicencesScreen extends StatefulWidget {
  const LicencesScreen({super.key});
  @override
  State<LicencesScreen> createState() => _LicencesScreenState();
}

class _LicencesScreenState extends State<LicencesScreen> {
  Map<String, List<LicenseEntry>>? _all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = <String, List<LicenseEntry>>{};
    await for (final l in LicenseRegistry.licenses) {
      for (final p in l.packages) {
        (all[p] ??= []).add(l);
      }
    }
    if (mounted) setState(() => _all = all);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), skin = SkinScope.of(context), all = _all;
    if (all == null) {
      return WheelList(
        header: const MessagePanel(busy: true, title: 'One moment', text: 'Collecting the licences.'),
        rows: const [],
      );
    }
    final names = all.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return WheelList(key: const ValueKey('list'), rows: [
      for (final n in names)
        WheelRow(n,
            chevron: true,
            onSelect: () => app.nav.push<void>(
                n,
                (_) => WheelScroll(children: [
                      for (final l in all[n]!)
                        for (final p in l.paragraphs)
                          Padding(
                            padding: EdgeInsets.only(bottom: 10, left: p.indent > 0 ? p.indent * 10.0 : 0),
                            child: Text(p.text, style: readingText(skin.ink, size: 14)),
                          ),
                    ]))),
    ]);
  }
}
