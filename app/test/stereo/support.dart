library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundlounge/device/device_shell.dart';
import 'package:soundlounge/desktop/desktop_window.dart';

import '../ui/fakes.dart';
import '../ui/support.dart';

/// A window that is big or not when told so, and notes everything else.
class BigHousing implements Housing {
  BigHousing({bool big = true}) : big = ValueNotifier(big);
  @override
  final ValueNotifier<bool> big;
  final calls = <String>[];
  @override
  void toggleBig() {
    calls.add('toggleBig');
    big.value = !big.value;
  }

  @override
  void drag() => calls.add('drag');
  @override
  void menu() => calls.add('menu');
  @override
  void minimise() => calls.add('minimise');
  @override
  void quit() {}
  @override
  void close() => calls.add('close');
  @override
  void enlarge(Size least) => calls.add('enlarge');
  @override
  void shrinkBack() => calls.add('shrinkBack');
}

const laptop = Size(1536, 864);

/// [show], but filling the screen.
Future<BigHousing> showBig(WidgetTester t, Rig r, {Size size = laptop, double dpr = 1, double text = 1, bool still = false}) async {
  final housing = BigHousing();
  desktopHousing = housing;
  addTearDown(() => desktopHousing = null);
  await show(t, r, size: size, dpr: dpr, text: text, still: still);
  return housing;
}
