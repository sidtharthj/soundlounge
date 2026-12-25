// The parts under test come with flutter_secure_storage and path_provider.
// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_secure_storage_windows/flutter_secure_storage_windows.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:soundlounge/spotify/secrets.dart';

class _Here extends PathProviderPlatform {
  _Here(this.dir);
  final Directory dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir.path;
}

void main() {
  // Runs the real Windows encryption, on a file of its own.
  test('Windows keeps secrets encrypted, without its native half', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final dir = await Directory.systemTemp.createTemp('secrets');
    addTearDown(() => dir.delete(recursive: true));
    PathProviderPlatform.instance = _Here(dir);
    FlutterSecureStoragePlatform.instance = FlutterSecureStorageWindows();
    const s = DeviceSecrets();
    expect(await s.read('a'), isNull);
    await s.write('a', 'not-a-real-token');
    expect(await s.read('a'), 'not-a-real-token');
    final file = dir.listSync().whereType<File>().single;
    expect(String.fromCharCodes(file.readAsBytesSync()), isNot(contains('not-a-real-token')));
    await s.delete('a');
    expect(await s.read('a'), isNull);
  }, skip: !Platform.isWindows);
}
