import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:phonl/data/app_folder.dart';

void main() {
  late Directory root, now, old;
  File at(Directory d, String path) => File('${d.path}/$path');
  void put(Directory d, String path, String text) => at(d, path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  setUp(() {
    root = Directory.systemTemp.createTempSync('app_folder');
    now = Directory('${root.path}/PhonL/PhonL')..createSync(recursive: true);
    old = Directory('${root.path}/SoundLounge/SoundLounge');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('the library and the rest come along, once', () async {
    put(old, 'library/mixtapes.json', 'mine');
    put(old, 'web/EBWebView/cookies', 'signed in');
    expect((await moveIn(now, old)).path, now.path);
    expect(at(now, 'library/mixtapes.json').readAsStringSync(), 'mine');
    expect(at(now, 'web/EBWebView/cookies').readAsStringSync(), 'signed in');
    expect(old.parent.existsSync(), isFalse);
    expect((await moveIn(now, old)).path, now.path);
    expect(at(now, 'library/mixtapes.json').readAsStringSync(), 'mine');
  });

  test('a new user has nothing to bring', () async {
    expect((await moveIn(now, old)).path, now.path);
    expect(now.listSync(), isEmpty);
  });

  test('a library that is here already is never replaced, and the old one stays', () async {
    put(now, 'library/mixtapes.json', 'new');
    put(old, 'library/mixtapes.json', 'old');
    put(old, 'web/x', 'x');
    expect((await moveIn(now, old)).path, now.path);
    expect(at(now, 'library/mixtapes.json').readAsStringSync(), 'new');
    expect(at(old, 'library/mixtapes.json').readAsStringSync(), 'old');
    expect(at(now, 'web/x').existsSync(), isTrue);
  });

  test('an old browser folder that was left behind does not keep its sign-in for ever', () async {
    put(now, 'library/a', 'a');
    put(now, 'web/cookies', 'new');
    put(old, 'web/cookies', 'old');
    expect((await moveIn(now, old)).path, now.path);
    expect(at(now, 'web/cookies').readAsStringSync(), 'new');
    expect(old.parent.existsSync(), isFalse);
  });

  test('something else beside the old folder is left alone', () async {
    put(old, 'library/a', 'a');
    put(old.parent, 'other/b', 'b');
    await moveIn(now, old);
    expect(at(old.parent, 'other/b').existsSync(), isTrue);
  });

  test('a library that is held by another program is used where it is', () async {
    put(old, 'library/mixtapes.json', 'mine');
    final held = at(old, 'library/mixtapes.json').openSync();
    try {
      expect((await moveIn(now, old)).path, old.path);
      expect(at(old, 'library/mixtapes.json').readAsStringSync(), 'mine');
    } finally {
      held.closeSync();
    }
    expect((await moveIn(now, old)).path, now.path);
    expect(at(now, 'library/mixtapes.json').readAsStringSync(), 'mine');
  }, skip: !Platform.isWindows);
}
