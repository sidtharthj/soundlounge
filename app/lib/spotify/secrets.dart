import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/models.dart';

/// The system's store for passwords and keys. Throws [AppFailure] only.
abstract interface class Secrets {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

class DeviceSecrets implements Secrets {
  const DeviceSecrets();
  // The other macOS keychain needs a paid developer account.
  static const _store = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
    // The part that reads old versions' storage is left out, see packages/flutter_secure_storage_windows.
    wOptions: WindowsOptions(useBackwardCompatibility: false),
  );

  @override
  Future<String?> read(String name) => _run(() => _store.read(key: name));
  @override
  Future<void> write(String name, String value) => _run(() => _store.write(key: name, value: value));
  @override
  Future<void> delete(String name) => _run(() => _store.delete(key: name));

  static Future<T> _run<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on Exception catch (e) {
      throw AppFailure(FailureKind.storage, 'The secure storage of this device could not be used.',
          e is PlatformException ? e.code : e.runtimeType);
    }
  }
}
