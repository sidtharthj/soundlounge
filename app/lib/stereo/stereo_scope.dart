library;

import 'package:flutter/widgets.dart';

/// Marks what is shown on the stereo's displays, where the song, its picture and its place have
/// displays of their own.
class StereoScope extends InheritedWidget {
  const StereoScope({super.key, required super.child});
  static bool of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<StereoScope>() != null;
  @override
  bool updateShouldNotify(StereoScope old) => false;
}
