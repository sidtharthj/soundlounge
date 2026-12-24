library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../device/device_nav.dart';
import '../device/pixel.dart';
import '../device/skin.dart';
import '../device/wheel_list.dart';
import 'app.dart';

const appVersion = '2.0.0';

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
        WheelRow('Colour', detail: Skin.at(lib.setting('skin', 0)).name, chevron: true, onSelect: () => open('Colour', const SkinScreen())),
        toggle('Click sound', 'click', false),
        if (app.system.hasHaptics) toggle('Vibration', 'haptics', true),
        toggle('Pixel covers', 'pixelArt', true),
        WheelRow('YouTube', detail: app.youtubeOn ? 'On' : 'Off', chevron: true, onSelect: () => open('YouTube', const YouTubeSetting())),
        WheelRow('Backup', chevron: true, onSelect: () => open('Backup', const BackupScreen())),
        WheelRow('Controls', chevron: true, onSelect: () => open('Controls', const ControlsScreen())),
        WheelRow('About', chevron: true, onSelect: () => open('About', const AboutScreen())),
      ]),
    );
  }
}

/// The device changes colour while the wheel moves over the names. Going back undoes it.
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
            if (await app.attempt(() => app.library.setSetting('skin', i)) && mounted) app.nav.pop();
          }),
      ],
    );
  }
}

class YouTubeSetting extends StatelessWidget {
  const YouTubeSetting({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.library,
      builder: (_, _) {
        final on = app.youtubeOn;
        return WheelList(
          header: MessagePanel(
            title: on ? 'YouTube is on' : 'YouTube is off',
            text: 'Plays sound only. YouTube does not approve of apps like this one and may refuse songs at any time.',
          ),
          rows: [
            WheelRow(on ? 'Switch off' : 'Switch on', onSelect: () => app.attempt(() async {
                  await app.library.setSetting('youtube', !on);
                  // Do not leave search pointing at a source that is no longer offered.
                  if (on && app.library.setting('source', 'audius') == 'youtube') {
                    await app.library.setSetting('source', 'audius');
                  }
                })),
            WheelRow('Back', onSelect: app.nav.pop),
          ],
        );
      },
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
        text: 'A backup holds your likes, tapes, recent songs and settings. Music files are not included.',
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
              await app.library.importBackup(s);
              app.nav.say('Backup loaded.');
            })),
      ],
    );
  }
}

class ControlsScreen extends StatelessWidget {
  const ControlsScreen({super.key});
  @override
  Widget build(BuildContext context) => const PlainPage([
        ('Wheel', 'Turn to move through a list. On Now playing it sets the volume.'),
        ('Centre button', 'Select. Hold it on a song for more options. On Now playing, press it to turn the wheel into a seek control.'),
        ('MENU', 'Go back. Hold it to go home.'),
        ('Cover', 'Press and hold to see the original picture.'),
        ('Keyboard', 'Up and down turn the wheel, enter selects, shift and enter opens options, escape goes back, space plays and pauses, left and right change song, slash opens search.'),
        ('Mouse', 'The mouse wheel turns the wheel. Right-click a song for options.'),
      ]);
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
        text: 'Version $appVersion. Free, without ads or accounts. Nothing you do here is sent to us.',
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
  Widget build(BuildContext context) => const PlainPage([
        ('Songs', 'Every song belongs to its artist. Hold the centre button on a song and choose credit to see its page and licence.'),
        ('Audius', 'Music and covers come from the open Audius network, audius.co.'),
        ('Internet Archive', 'Recordings come from the Internet Archive, archive.org, a non-profit library.'),
        ('YouTube', 'Off unless you switch it on. SoundLounge has no connection with YouTube.'),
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
            Text(text, style: readingText(skin.ink, size: 15.5)),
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
        itemCount: widget.children.length,
        itemBuilder: (_, i) => widget.children[i],
      );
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
        rows: [WheelRow('Cancel', onSelect: app.nav.pop)],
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
