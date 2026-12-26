/// What counts as a newer version, what is accepted as its file, and the page in Settings.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phonl/core/models.dart';
import 'package:phonl/screens/settings.dart';
import 'package:phonl/screens/update.dart';
import 'package:phonl/update/updater.dart';

import '../ui/fakes.dart';
import '../ui/support.dart';

class FakeInstaller implements Installer {
  final List<String> given = [];
  bool fails = false;
  @override
  String get ending => '-windows-setup.exe';
  @override
  bool get closes => true;
  @override
  Future<void> install(File file) async {
    if (fails) throw const FileSystemException('no');
    given.add(utf8.decode(file.readAsBytesSync()));
  }
}

const program = 'the new program';
const place = 'https://github.com/sidtharthj/PhonL/releases/download/v2.6.0/PhonL-2.6.0-windows-setup.exe';

Map<String, Object?> release({String tag = 'v2.6.0', String file = place, String? sum, int? size, String name = 'PhonL-2.6.0-windows-setup.exe'}) => {
      'tag_name': tag,
      'draft': false,
      'prerelease': false,
      'body': '**Louder.** See [this](https://x.y).\r\n\r\n\r\n\r\n## Also\n- `quieter`',
      'assets': [
        {'name': 'PhonL-2.6.0-android.apk', 'size': 1, 'browser_download_url': 'https://github.com/a', 'digest': 'sha256:00'},
        {
          'name': name,
          'size': size ?? program.length,
          'browser_download_url': file,
          'digest': 'sha256:${sum ?? sha256.convert(utf8.encode(program))}',
        },
      ],
    };

void main() {
  setUpAll(loadFonts);
  late Directory dir;
  late FakeInstaller installer;
  final asked = <Uri>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('update_test');
    installer = FakeInstaller();
    asked.clear();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Updater updater(Object? answer, {String sent = program, int status = 200, String own = '2.5.0', Stream<List<int>>? slowly}) => Updater(
        current: Version.parse(own)!,
        installer: installer,
        folder: () async => Directory('${dir.path}/update'),
        client: () => MockClient.streaming((r, _) async {
          asked.add(r.url);
          if (r.url.host == 'api.github.com') {
            return http.StreamedResponse(Stream.value(utf8.encode(answer is String ? answer : jsonEncode(answer))), status);
          }
          return http.StreamedResponse(slowly ?? Stream.value(utf8.encode(sent)), 200);
        }),
      );

  test('versions are compared as numbers', () {
    Version v(String s) => Version.parse(s)!;
    expect(v('v2.10.0').compareTo(v('2.9.9')), 1);
    expect(v('2.5.0').compareTo(v('v2.5.0')), 0);
    expect(v('2.5.1').compareTo(v('3.0.0')), -1);
    for (final odd in ['', '2.5', '2.5.0-beta', 'v2.5.0\n', '2.5.0/..', '999999.0.0']) {
      expect(Version.parse(odd), isNull, reason: odd);
    }
    expect(Version.parse(appVersion), isNotNull);
  });

  test('a newer version is found, fetched, checked and handed over', () async {
    final u = updater(release());
    await u.look();
    final next = u.state.value.next!;
    expect((u.state.value.step, '${next.version}'), (UpdateStep.found, '2.6.0'));
    expect(next.news, 'Louder. See this.\n\nAlso\n- quieter');
    expect(await u.fetch(), isTrue);
    expect(u.state.value.step, UpdateStep.ready);
    await u.install();
    expect(installer.given, [program]);
    expect(asked, [Uri.parse('https://api.github.com/repos/sidtharthj/PhonL/releases/latest'), Uri.parse(place)]);
  });

  test('the same or an older version is no update, nor one without a file for this system', () async {
    for (final u in [
      updater(release(), own: '2.6.0'),
      updater(release(), own: '3.0.0'),
      updater(release(name: 'PhonL-2.6.0-macos.dmg')),
      updater(release()..['prerelease'] = true),
    ]) {
      await u.look();
      expect(u.state.value.step, UpdateStep.current);
      expect(await u.fetch(), isFalse);
    }
  });

  test('files from anywhere else, or that cannot be checked, are refused', () async {
    for (final r in [
      release(file: 'https://example.com/sidtharthj/PhonL/releases/download/v2.6.0/x-windows-setup.exe'),
      release(file: place.replaceFirst('https', 'http')),
      release(file: place.replaceFirst('sidtharthj', 'somebody')),
      release(file: place.replaceFirst('releases/download', '../other/releases/download')),
      release(sum: 'abc'),
      release(size: 0),
      release(size: 1 << 40),
      release(tag: 'newest'),
      'not json',
      '[]',
    ]) {
      final u = updater(r);
      await u.look();
      expect((u.state.value.step, u.state.value.next), (UpdateStep.failed, null), reason: '$r');
    }
  });

  test('a file that is not what GitHub describes is thrown away', () async {
    for (final sent in ['the bad program', 'the new', '$program and more']) {
      final u = updater(release(), sent: sent);
      await u.look();
      expect(await u.fetch(), isFalse, reason: sent);
      expect(u.state.value.failure!.message, contains('damaged'));
      expect(Directory('${dir.path}/update').existsSync(), isFalse);
      await u.install();
      expect(installer.given, isEmpty);
    }
  });

  test('a file that was changed after its check is not installed', () async {
    final u = updater(release());
    await u.look();
    await u.fetch();
    Directory('${dir.path}/update').listSync().whereType<File>().single.writeAsStringSync('another program!');
    await u.install();
    expect(installer.given, isEmpty);
    expect(u.state.value.step, UpdateStep.failed);
    expect(await u.fetch(), isTrue);
    await u.install();
    expect(installer.given, [program]);
  });

  test('a download can be stopped', () async {
    final bytes = StreamController<List<int>>();
    final u = updater(release(), slowly: bytes.stream);
    await u.look();
    final done = u.fetch();
    bytes.add(utf8.encode('the'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((u.state.value.step, u.state.value.part), (UpdateStep.fetching, 3 / program.length));
    u.stop();
    bytes.addError(http.ClientException('closed'));
    await bytes.close();
    expect(await done, isFalse);
    expect(u.state.value.step, UpdateStep.found);
  });

  test('trouble is a plain sentence, or silence when nobody asked', () async {
    final loud = updater('', status: 503), quiet = updater('', status: 503);
    await loud.look();
    await quiet.look(quietly: true);
    expect((loud.state.value.failure!.kind, quiet.state.value.step), (FailureKind.unavailable, UpdateStep.idle));
    final u = updater(release());
    installer.fails = true;
    await u.look();
    await u.fetch();
    await u.install();
    expect((u.state.value.step, u.state.value.next == null), (UpdateStep.failed, false));
  });

  group('on the player', () {
    Rig rig(Updater u) => Rig(updates: u)..fill();
    Future<void> real(WidgetTester t) async {
      // Files are written in real time, one step after the other.
      for (var i = 0; i < 25; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
        await t.pump();
      }
      await settle(t);
    }

    testWidgets('Settings, Updates: looks at once, and one press updates', (t) async {
      final r = rig(updater(release()));
      await show(t, r);
      unawaited(r.app.nav.push('Settings', (_) => const SettingsScreen()));
      await settle(t);
      await t.tap(find.text('Updates'));
      await settle(t);
      await real(t);
      expect(find.text('Version 2.6.0 is out'), findsOneWidget);
      await shoot(t, 'update_found');
      await t.tap(find.text('What is new'));
      await settle(t);
      expect(find.textContaining('Louder.'), findsOneWidget);
      r.app.nav.pop();
      await settle(t);
      await t.tap(find.text('Update now'));
      await real(t);
      expect(installer.given, [program]);
    });

    testWidgets('it is not installed under somebody who has gone back to the music', (t) async {
      final bytes = StreamController<List<int>>();
      final r = rig(updater(release(), slowly: bytes.stream));
      await show(t, r);
      unawaited(r.app.nav.push('Updates', (_) => const UpdateScreen()));
      await settle(t);
      await real(t);
      await t.tap(find.text('Update now'));
      await real(t);
      expect(find.text('Stop'), findsOneWidget);
      r.app.nav.home();
      await settle(t);
      bytes.add(utf8.encode(program));
      unawaited(bytes.close());
      await real(t);
      expect(installer.given, isEmpty);
      expect(r.app.updates!.state.value.step, UpdateStep.ready);
      unawaited(r.app.nav.push('Updates', (_) => const UpdateScreen()));
      await settle(t);
      await t.tap(find.text('Install now'));
      await real(t);
      expect(installer.given, [program]);
    });

    testWidgets('looking by itself: once after the start, told once, and not when it is off', (t) async {
      final r = rig(updater(release()));
      await show(t, r);
      final watch = UpdateWatch(r.app);
      await t.pump(const Duration(seconds: 9));
      await settle(t);
      expect((asked.length, r.library.settings['updateTold']), (1, '2.6.0'));
      expect(find.textContaining('Version 2.6.0 is out'), findsWidgets);
      await t.pump(const Duration(seconds: 10));
      r.library.settings['updateLook'] = false;
      await t.pump(const Duration(days: 1));
      expect(asked.length, 1);
      watch.dispose();
    });
  });
}
