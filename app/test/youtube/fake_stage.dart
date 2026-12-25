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

  @override
  Future<void> signOut() async => signedOut++;
}
