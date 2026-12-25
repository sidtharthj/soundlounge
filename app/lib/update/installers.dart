/// How each system takes a new version of the app.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../desktop/desktop_window.dart' show desktopHousing;
import 'updater.dart';

Installer? systemInstaller() => Platform.isWindows
    ? const WindowsInstaller()
    : Platform.isAndroid
        ? const AndroidInstaller()
        : Platform.isMacOS
            ? const MacInstaller()
            : null;

Future<Directory> updateFolder() async => Directory(p.join((await getApplicationCacheDirectory()).path, 'update'));

/// Closes as when the user quits, so that everything is written down first.
Future<void> _close() async {
  await Future<void>.delayed(const Duration(milliseconds: 600));
  desktopHousing?.quit();
}

/// The setup waits until the app has closed, replaces it and opens it again; see packaging/windows.iss.
class WindowsInstaller implements Installer {
  const WindowsInstaller();
  @override
  String get ending => '-windows-setup.exe';
  @override
  bool get closes => true;
  @override
  Future<void> install(File file) async {
    await Process.start(file.path, const ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/UPDATE=1'], mode: ProcessStartMode.detached);
    await _close();
  }
}

/// Android asks the user, and only takes a version signed with the same key.
class AndroidInstaller implements Installer {
  const AndroidInstaller();
  static const _channel = MethodChannel('soundlounge/update');
  @override
  String get ending => '-android.apk';
  @override
  bool get closes => false;
  @override
  Future<void> install(File file) => _channel.invokeMethod<void>('install', file.path);
}

/// The app is shut in, for safety, and may not replace itself. It opens the disk image; the user drags the app over.
class MacInstaller implements Installer {
  const MacInstaller();
  @override
  String get ending => '-macos.dmg';
  @override
  bool get closes => true;
  @override
  Future<void> install(File file) async {
    if (!await launchUrl(Uri.file(file.path))) {
      throw const AppFailure(FailureKind.unknown, 'The Mac did not open the update.');
    }
    await _close();
  }
}
