import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/screens/app.dart';

void main() {
  test('copied error details do not name the user', () {
    expect(withoutUser(r"Cannot open file, path = 'C:\Users\Jo Doe\AppData\x.json' (OS Error: 5)"),
        r"Cannot open file, path = 'C:\Users\...\AppData\x.json' (OS Error: 5)");
    expect(withoutUser('/Users/jo/Library/x and /home/jo/y'), '/Users/.../Library/x and /home/.../y');
    expect(withoutUser("path = '/Users/jo'"), "path = '/Users/...'");
    expect(withoutUser('No space left on device'), 'No space left on device');
  });
}
