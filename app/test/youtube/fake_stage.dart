import 'package:flutter/widgets.dart';
import 'package:soundlounge/audio/engine.dart';
import 'package:soundlounge/youtube/youtube_stage.dart';

/// Shows a plain red picture and remembers what it was told.
class FakeStage implements YouTubeStage {
  @override
  final ValueNotifier<bool> active = ValueNotifier(true);
  bool? seen;
  int signedOut = 0;
  ValueChanged<bool?>? done;
  @override
  AudioEngine get engine => throw UnimplementedError();
  @override
  Widget build(BuildContext context) => const ColoredBox(key: ValueKey('picture'), color: Color(0xFF8A2020));
  @override
  set visible(bool v) => seen = v;
  @override
  Widget signInPage({required ValueChanged<bool?> onDone}) {
    done = onDone;
    return const Text('Google');
  }

  FakeSignInWindow? window;
  @override
  SignInWindow? signInWindow() => window;

  @override
  Future<void> signOut() async => signedOut++;
}

class FakeSignInWindow implements SignInWindow {
  final calls = <String>[];
  bool? signedIn = false;
  bool broken = false;
  @override
  Future<void> show() async {
    calls.add('show');
    if (broken) throw StateError('no window');
  }

  @override
  Future<bool?> check() async {
    calls.add('check');
    return signedIn;
  }

  @override
  void close() => calls.add('close');
}
