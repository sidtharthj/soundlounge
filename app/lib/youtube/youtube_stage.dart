/// YouTube's own embedded player. It must be visible, unobstructed and at least 200 by 200 pixels
/// whenever it plays.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../audio/engine.dart';

/// A browser window beside the app that shares its sign-in with YouTube's player.
abstract interface class SignInWindow {
  /// Opens the window. Throws when it cannot.
  Future<void> show();

  /// Whether the user is signed in by now, or null when Google does not answer.
  Future<bool?> check();
  void close();
}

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

  /// Google's page in a browser window of its own, or null where [signInPage] is the way.
  SignInWindow? signInWindow();

  /// Forgets everything YouTube has stored in this app.
  Future<void> signOut();
}
