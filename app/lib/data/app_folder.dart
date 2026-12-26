import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where the library and the web player's profile are kept.
Future<Directory> appFolder() => _folder ??= _find();
Future<Directory>? _folder;

/// Windows names the folder after the app, which was called SoundLounge up to version 2.4. The other systems go by
/// an id that has stayed the same.
Future<Directory> _find() async {
  final now = await getApplicationSupportDirectory();
  if (!Platform.isWindows) return now;
  return moveIn(now, Directory(p.join(now.parent.parent.path, 'SoundLounge', 'SoundLounge')));
}

/// Brings what is in [old] over to [now], and says which of the two to use. Whatever is in [now] already stays as it is.
/// When the library cannot be moved, because another program holds it, the old folder does for this time.
Future<Directory> moveIn(Directory now, Directory old) async {
  try {
    if (!await old.exists()) return now;
    final all = await old.list().toList();
    // The library first: it is what must not be lost, and it decides.
    all.sort((a, b) => (p.basename(b.path) == 'library' ? 1 : 0) - (p.basename(a.path) == 'library' ? 1 : 0));
    for (final one in all) {
      final name = p.basename(one.path), to = p.join(now.path, name);
      if (await FileSystemEntity.type(to) != FileSystemEntityType.notFound) {
        // The browser's folder was held when the rest moved, and a new one has taken its place. The old one may still
        // hold a sign-in, which signing out would not reach.
        if (name == 'web') await one.delete(recursive: true);
        continue;
      }
      try {
        await one.rename(to);
      } on FileSystemException {
        if (name == 'library') return old;
      }
    }
    // Only when they are empty; delete refuses otherwise.
    await old.delete();
    await old.parent.delete();
  } on FileSystemException {
    // Something is left there, which harms nobody.
  }
  return now;
}
