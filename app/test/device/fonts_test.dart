/// Every typeface from somebody else is shown with its licence, which the app reads from `assets/`.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each typeface has its licence where the app looks for it', () {
    final families = [
      for (final m in RegExp(r'- family: (.+)').allMatches(File('pubspec.yaml').readAsStringSync())) m[1]!.trim(),
    ]..remove('Pocket Digits'); // Drawn for this app.
    final main = File('lib/main.dart').readAsStringSync();
    expect(families, contains('Righteous'));
    for (final family in families) {
      expect(main, contains("'$family'"));
      expect(File('assets/OFL-${family.replaceAll(' ', '')}.txt').readAsStringSync(), contains('SIL Open Font License'));
    }
  });
}
