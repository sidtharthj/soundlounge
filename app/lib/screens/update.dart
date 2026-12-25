/// Settings, Updates.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../device/pixel.dart';
import '../device/wheel_list.dart';
import '../update/updater.dart';
import 'app.dart';
import 'settings.dart';

class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key});
  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  late final App _app = AppScope.of(context);
  late final Updater _updates = _app.updates!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_updates.state.value.step == UpdateStep.idle) Timer.run(() => mounted ? _updates.look() : null);
  }

  Future<void> _update() async {
    // Somebody who has gone back to the music does not want the app to close under it.
    if (await _updates.fetch() && mounted) {
      await _updates.install();
    } else if (_updates.state.value.step == UpdateStep.ready) {
      _app.nav.say('The update is ready in Settings, Updates.');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_updates.state, _app.library]),
        builder: (context, _) {
          final s = _updates.state.value, next = s.next, own = _app.library.setting('updateLook', true);
          final how = !_updates.installer.closes
              ? 'Your phone asks once more before it installs it.'
              : _updates.installer.ending.endsWith('.dmg')
                  ? 'SoundLounge closes and a window opens. Drag the app onto Applications there and choose Replace.'
                  : 'SoundLounge closes for a moment and opens again by itself.';
          final keeps = 'Your songs, tapes and settings stay.';
          return WheelList(
            header: switch (s.step) {
              UpdateStep.idle || UpdateStep.looking => const MessagePanel(busy: true, title: 'One moment', text: 'Looking for a newer version.'),
              UpdateStep.current =>
                const MessagePanel(glyph: Glyph.heart, title: 'Up to date', text: 'Version $appVersion is the newest there is.'),
              UpdateStep.found => MessagePanel(title: 'Version ${next!.version} is out', text: 'You have $appVersion. $how $keeps'),
              UpdateStep.fetching => MessagePanel(
                  busy: true, title: 'Fetching ${next!.version}', text: '${(s.part * 100).floor()}% of ${(next.size / 1e6).round()} MB.'),
              UpdateStep.ready => MessagePanel(title: 'Version ${next!.version} is ready', text: '$how $keeps'),
              UpdateStep.failed => MessagePanel(glyph: Glyph.warn, title: 'That did not work', text: s.failure!.message),
            },
            rows: [
              if (s.step == UpdateStep.fetching)
                WheelRow('Stop', onSelect: _updates.stop)
              else if (s.step == UpdateStep.ready)
                WheelRow('Install now', onSelect: _updates.install)
              else if (next != null && s.step != UpdateStep.looking)
                WheelRow(s.step == UpdateStep.failed ? 'Try again' : 'Update now', onSelect: _update)
              else if (s.step != UpdateStep.looking && s.step != UpdateStep.idle)
                WheelRow('Look again', onSelect: _updates.look),
              if (next != null && next.news.isNotEmpty)
                WheelRow('What is new',
                    chevron: true,
                    onSelect: () => _app.nav.push<void>('What is new', (_) => PlainPage([('Version ${next.version}', next.news)]))),
              WheelRow('Look by itself',
                  detail: own ? 'On' : 'Off', onSelect: () => _app.attempt(() => _app.library.setSetting('updateLook', !own))),
            ],
          );
        },
      );
}

/// Looks after the start and once a day, and mentions each new version once.
class UpdateWatch {
  UpdateWatch(this.app) {
    _next = Timer(const Duration(seconds: 8), _look);
  }
  final App app;
  late Timer _next;
  bool _over = false;

  Future<void> _look() async {
    final updates = app.updates;
    if (updates == null || _over) return;
    _next = Timer(const Duration(days: 1), _look);
    if (!app.library.setting('updateLook', true)) return;
    await updates.look(quietly: true);
    final next = updates.state.value.next;
    if (_over || next == null || app.library.setting('updateTold', '') == '${next.version}') return;
    app.nav.say('Version ${next.version} is out. See Settings, Updates.');
    await app.attempt(() => app.library.setSetting('updateTold', '${next.version}'));
  }

  void dispose() {
    _over = true;
    _next.cancel();
  }
}
