// Updates the real app once and says what happened. The library is a new and empty one, never the user's.
//   flutter build <system> --release -t tool/update_check.dart
// It takes itself for version 2.3.9 and fetches the newest release from GitHub. PHONL_RELEASE names a server on this
// computer that answers in GitHub's place: on Windows with a setup that keeps clear of the installed app, on GitHub's
// Mac because GitHub refuses questions from an address that many share.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:phonl/desktop/desktop_window.dart';
import 'package:phonl/main.dart' as real;
import 'package:phonl/update/installers.dart';
import 'package:phonl/update/updater.dart';

class _Folders extends PathProviderPlatform {
  _Folders(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getApplicationCachePath() async => dir;
  @override
  Future<String?> getTemporaryPath() async => dir;
}

final _log = Platform.environment['PHONL_CHECK'];
void _say(String s) {
  // ignore: avoid_print
  print('CHECK $s');
  if (_log case final log?) File(log).writeAsStringSync('CHECK $s\n', mode: FileMode.append, flush: true);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) PathProviderPlatform.instance = _Folders(Directory.systemTemp.createTempSync('phonl_check').path);
  FlutterError.onError = (e) => _say('FAILED ${e.exceptionAsString()}');
  openDesktopWindow();
  final again = _log != null && File(_log!).existsSync() && File(_log!).readAsStringSync().contains('CHECK installing');
  runApp(real.Root(start: () async {
    final app = await real.compose();
    // The app's own updater shares the folder, and would empty it: for that one, nothing is newer.
    await app.library.setSetting('updateLook', false);
    unawaited(Future<void>.delayed(const Duration(seconds: 3), () async {
      if (again) return _say('ok opened again from ${Platform.resolvedExecutable}\nCHECK done');
      final server = Platform.environment['PHONL_RELEASE'];
      final updates = Updater(
        current: const Version(2, 3, 9),
        installer: systemInstaller()!,
        folder: updateFolder,
        latest: server == null ? null : Uri.parse(server),
        from: server == null ? null : (u) => u.host == '127.0.0.1' || u.isScheme('https') && u.host == 'github.com',
      );
      await updates.look();
      final s = updates.state.value;
      _say('${s.next == null ? 'FAILED' : 'ok'} looked: ${s.step.name} ${s.next?.version} ${s.failure ?? ''}');
      final ok = await updates.fetch();
      _say('${ok ? 'ok' : 'FAILED'} fetched: ${updates.state.value.step.name} ${updates.state.value.failure ?? ''}');
      if (!ok) return;
      _say('installing');
      await updates.install();
      if (updates.state.value.failure case final f?) _say('FAILED to install: $f');
    }).catchError((Object e) => _say('FAILED $e')));
    return app;
  }));
}
