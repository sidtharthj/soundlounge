/// Finds newer versions among the project's releases on GitHub, fetches the one for this system, checks it and
/// hands it over to be installed. Sends nothing but the question itself.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../source/source_http.dart';

/// Three numbers, as in 2.5.0.
class Version implements Comparable<Version> {
  const Version(this.a, this.b, this.c);
  final int a, b, c;
  static Version? parse(String text) {
    final m = RegExp(r'^v?(\d{1,5})\.(\d{1,5})\.(\d{1,5})$').firstMatch(text);
    return m == null ? null : Version(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  @override
  int compareTo(Version o) => a != o.a ? a.compareTo(o.a) : (b != o.b ? b.compareTo(o.b) : c.compareTo(o.c));
  @override
  String toString() => '$a.$b.$c';
}

/// A newer version, and its file for this system.
class NewVersion {
  const NewVersion({required this.version, required this.news, required this.file, required this.size, required this.sha256});
  final Version version;

  /// What GitHub shows with it, as plain text.
  final String news;
  final Uri file;
  final int size;
  final String sha256;
}

enum UpdateStep { idle, looking, current, found, fetching, ready, failed }

class UpdateState {
  const UpdateState(this.step, {this.next, this.part = 0, this.failure});
  final UpdateStep step;
  final NewVersion? next;

  /// How much has been fetched, from 0 to 1.
  final double part;
  final AppFailure? failure;
}

/// The system's own way of installing a file.
abstract interface class Installer {
  /// How the name of this system's file ends.
  String get ending;

  /// Returns once the system has taken over. The app may have to close for it; see [closes].
  Future<void> install(File file);
  bool get closes;
}

class Updater {
  Updater({required this.current, required this.installer, required this.folder, http.Client Function()? client, Uri? latest, this.from})
      : _client = client ?? http.Client.new,
        _latest = latest ?? Uri.https('api.github.com', '/repos/$project/releases/latest');

  static const project = 'sidtharthj/PhonL';

  final Version current;
  final Installer installer;

  /// Holds nothing but the file that was fetched. Emptied when it is no longer wanted.
  final Future<Directory> Function() folder;
  final http.Client Function() _client;
  final Uri _latest;

  /// Where files may come from. Only checks of the updater itself set another place.
  final bool Function(Uri file)? from;

  final ValueNotifier<UpdateState> state = ValueNotifier(const UpdateState(UpdateStep.idle));
  File? _file;
  http.Client? _fetching;

  static const _most = 300 * 1024 * 1024, _service = 'GitHub';

  bool _ours(Uri u) =>
      from?.call(u) ?? (u.isScheme('https') && u.host == 'github.com' && u.path.startsWith('/$project/releases/download/'));

  /// Asks for the newest version. With [quietly], trouble is not worth a word.
  Future<void> look({bool quietly = false}) async {
    if (const [UpdateStep.looking, UpdateStep.fetching, UpdateStep.ready].contains(state.value.step)) return;
    final before = state.value;
    state.value = UpdateState(UpdateStep.looking, next: before.next);
    final client = _client();
    try {
      final r = await client.get(_latest, headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'PhonL',
      }).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw statusFailure(_service, r.statusCode);
      final next = _read(jsonDecode(utf8.decode(r.bodyBytes)));
      state.value = next == null ? const UpdateState(UpdateStep.current) : UpdateState(UpdateStep.found, next: next);
      if (next == null) await _clear();
    } catch (e) {
      state.value = quietly ? before : UpdateState(UpdateStep.failed, failure: errorFailure(_service, e));
    } finally {
      client.close();
    }
  }

  NewVersion? _read(Object? json) {
    const odd = AppFailure(FailureKind.unavailable, 'GitHub answered in a way this version does not understand.');
    if (json is! Map) throw odd;
    final version = Version.parse('${json['tag_name']}');
    if (version == null) throw odd;
    if (version.compareTo(current) <= 0 || json['draft'] == true || json['prerelease'] == true) return null;
    for (final a in json['assets'] is List ? json['assets'] as List : const <Object>[]) {
      if (a is! Map || !'${a['name']}'.endsWith(installer.ending)) continue;
      final file = Uri.tryParse('${a['browser_download_url']}'), size = a['size'];
      final sum = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch('${a['digest']}')?[1];
      if (file == null || !_ours(file) || size is! int || size <= 0 || size > _most || sum == null) throw odd;
      return NewVersion(version: version, news: plainNews('${json['body'] ?? ''}'), file: file, size: size, sha256: sum);
    }
    // Out already, but not yet for this system.
    return null;
  }

  /// Fetches the version that was found. True when its file is complete and is the one GitHub describes.
  Future<bool> fetch() async {
    final next = state.value.next;
    if (next == null || _fetching != null) return false;
    if (state.value.step == UpdateStep.ready) return true;
    state.value = UpdateState(UpdateStep.fetching, next: next);
    final client = _fetching = _client();
    File? part;
    IOSink? out;
    try {
      await _clear();
      final dir = await (await folder()).create(recursive: true);
      part = File(p.join(dir.path, 'update.part'));
      final r = await client.send(http.Request('GET', next.file)..headers['User-Agent'] = 'PhonL').timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw statusFailure(_service, r.statusCode);
      final sums = <Digest>[], sum = sha256.startChunkedConversion(ChunkedConversionSink<Digest>.withCallback(sums.addAll));
      out = part.openWrite();
      var got = 0, shown = 0;
      await out.addStream(r.stream.timeout(const Duration(seconds: 30)).map((bytes) {
        got += bytes.length;
        if (got > next.size) throw const _Damaged();
        sum.add(bytes);
        final percent = got * 100 ~/ next.size;
        if (percent > shown && identical(_fetching, client)) {
          shown = percent;
          state.value = UpdateState(UpdateStep.fetching, next: next, part: got / next.size);
        }
        return bytes;
      }));
      await out.close();
      out = null;
      sum.close();
      if (got != next.size || sums.single.toString() != next.sha256) throw const _Damaged();
      _file = await part.rename(p.join(dir.path, 'PhonL-${next.version}${installer.ending}'));
      state.value = UpdateState(UpdateStep.ready, next: next);
      return true;
    } catch (e) {
      try {
        await out?.close();
      } catch (_) {
        // The first trouble is the one to tell of.
      }
      await _clear();
      state.value = identical(_fetching, client)
          ? UpdateState(UpdateStep.failed, next: next, failure: switch (e) {
              _Damaged() => const AppFailure(FailureKind.unavailable, 'The download was damaged on the way, so try again.'),
              FileSystemException() => AppFailure(FailureKind.storage, 'The update could not be saved. Check that there is enough free space.', e),
              _ => errorFailure(_service, e),
            })
          : UpdateState(UpdateStep.found, next: next);
      return false;
    } finally {
      client.close();
      if (identical(_fetching, client)) _fetching = null;
    }
  }

  /// Stops [fetch].
  void stop() {
    final c = _fetching;
    _fetching = null;
    c?.close();
  }

  Future<void> install() async {
    final file = _file, next = state.value.next;
    if (file == null || next == null) return;
    try {
      if (!await file.exists()) throw const AppFailure(FailureKind.storage, 'The downloaded update is gone, so try again.');
      // It may have waited for hours since it was checked.
      if ((await sha256.bind(file.openRead()).first).toString() != next.sha256) {
        throw const AppFailure(FailureKind.unavailable, 'The downloaded update was changed by something, so it was not used. Try again.');
      }
      await installer.install(file);
    } catch (e) {
      _file = null;
      state.value = UpdateState(UpdateStep.failed,
          next: next, failure: e is AppFailure ? e : AppFailure(FailureKind.unknown, 'The update could not be started.', e));
    }
  }

  Future<void> _clear() async {
    _file = null;
    try {
      final dir = await folder();
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Still in use, for example by the installer that has just run. Next time.
    }
  }
}

class _Damaged implements Exception {
  const _Damaged();
}

/// Notes written for GitHub, without their marks.
String plainNews(String text) {
  final plain = text
      .replaceAll('\r', '')
      .replaceAll(RegExp(r'<[^>]*>|\*\*|`'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'^#+ *', multiLine: true), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return plain.length <= 4000 ? plain : '${plain.substring(0, 4000)}...';
}
