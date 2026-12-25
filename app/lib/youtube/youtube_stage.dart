/// YouTube's own embedded player. It must be visible, unobstructed and at least 200 by 200 pixels
/// whenever it plays.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../audio/engine.dart';

abstract class YouTubeStage {
  /// Plays tracks whose source is 'youtube'.
  AudioEngine get engine;

  /// True while a YouTube song is loaded and the picture must be on screen.
  ValueListenable<bool> get active;

  /// The player itself. Mount it once, and never put anything over it.
  Widget build(BuildContext context);

  /// Told by the screen whether the picture is fully visible and large enough. Pauses when it is not.
  set visible(bool value);

  /// YouTube's own sign-in page. [onDone] is told whether Google let the user in.
  Widget signInPage({required ValueChanged<bool?> onDone});

  /// Forgets everything YouTube has stored in this app.
  Future<void> signOut();
}
