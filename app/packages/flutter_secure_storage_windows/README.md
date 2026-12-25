A copy of [flutter_secure_storage_windows](https://pub.dev/packages/flutter_secure_storage_windows) 4.2.2 without its C++ part.

The Dart code, unchanged, encrypts with Windows' own data protection. The C++ part only reads what old versions of the
package stored, which SoundLounge never used, and it would need the optional ATL component of Visual Studio.
