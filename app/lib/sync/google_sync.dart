/// Keeps the library the same on all of the user's devices, through their own Google account.
///
/// Every device writes a file of its own and reads those of the others. So no two of them ever write to the same place,
/// and it does not matter which of them are on, or when. See [SharedState] for how the copies become one.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../bring/wanted.dart';
import '../core/models.dart';
import '../data/json_store.dart';
import '../data/local_library.dart';
import 'drive.dart';
import 'pass_store.dart';
import 'shared_state.dart';

@immutable
class SyncState {
  const SyncState({this.on = false, this.busy = false, this.last, this.trouble, this.email, this.newer = false, this.damaged = false, this.sure = false});

  /// Somebody is signed in here, or was until Google ended it. Then [trouble] says so.
  final bool on;
  final bool busy;

  /// When everything was last the same everywhere.
  final DateTime? last;
  final AppFailure? trouble;
  final String? email;

  /// Another device has a newer version of the app, whose copy this one cannot read.
  final bool newer;

  /// A copy of another device made no sense and was left out.
  final bool damaged;

  /// There has been a complete round since the app was opened.
  final bool sure;

  bool get mustSignIn => trouble?.kind == FailureKind.needsVerification;

  SyncState copy({bool? busy, DateTime? last, AppFailure? trouble, String? email, bool? newer, bool? damaged, bool? sure}) => SyncState(
      on: on,
      busy: busy ?? this.busy,
      last: last ?? this.last,
      trouble: trouble,
      email: email ?? this.email,
      newer: newer ?? this.newer,
      damaged: damaged ?? this.damaged,
      sure: sure ?? this.sure);
}

/// What the screens need of [GoogleSync].
abstract interface class Sync {
  ValueListenable<SyncState> get state;
  Future<bool> signIn(void Function(SignInTask task) show);
  void cancel();
  Future<void> now();
  Future<void> signOut();
  Future<void> deleteCopies();
}

class GoogleSync implements Sync {
  GoogleSync({
    required this.library,
    required this.cloud,
    required Directory dir,
    PassStore? pass,
    DateTime Function()? now,
    this.settle = const Duration(seconds: 8),
    this.every = const Duration(minutes: 5),
  })  : _pass = pass ?? PassStore(dir),
        _now = now ?? DateTime.now {
    _store = JsonStore(dir, 'sync', () => _notes.toJson(), isValid: (x) => x is Map);
  }

  final LocalLibrary library;
  final CloudFolder cloud;
  final PassStore _pass;
  final DateTime Function() _now;
  late final JsonStore _store;

  /// How long to wait after a change, as the next one often follows at once.
  final Duration settle;

  /// How often to look for changes made elsewhere while the app is open.
  final Duration every;

  @override
  final ValueNotifier<SyncState> state = ValueNotifier(const SyncState());

  _Notes _notes = _Notes.fresh();
  AppLifecycleListener? _life;
  Timer? _soon, _regular, _noting;
  DateTime? _changed;
  int _misses = 0;
  bool _taking = false, _closed = false, _deleting = false;

  /// False until it is known whether somebody is signed in here. Until then nothing may be written.
  bool _opened = false;
  Future<void>? _opening;

  /// What of the library was last seen. Much else in it changes all the time, such as how far a song has played.
  SharedView? _seen;

  /// Copies that made no sense, by id, with their sums. There is no use in fetching them again.
  final Map<String, String> _damaged = {};

  /// Counts up with every sign-in and sign-out, so that a round of the one before ends without a trace.
  int _turn = 0;
  Future<void>? _running;

  static const _name = 'phonl-', _ending = '.json.gz';
  static const _maxText = 50 * 1024 * 1024, _maxDevices = 100;

  /// A device nobody has used for this long: what it had is in all the other files.
  static const _forgotten = Duration(days: 120);

  /// Goes on with the sign-in from last time. Returns at once when there is none.
  /// Never throws.
  Future<void> start() async {
    if (_opened || _closed) return;
    try {
      await (_opening ??= _open());
    } on AppFailure catch (e) {
      _opening = null;
      if (_closed) return;
      // Another program holds a file. What is in it is still good, so nothing is begun anew.
      state.value = SyncState(on: true, trouble: e);
      _in(const Duration(seconds: 30));
    }
  }

  Future<void> _open() async {
    final pass = await _pass.read();
    if (_closed) return;
    if (_life == null) {
      _seen = library.shared;
      library.addListener(_onLibrary);
      _life = AppLifecycleListener(onResume: () => _in(const Duration(seconds: 1)), onHide: _onHide);
    }
    if (pass == null) {
      _opened = true;
      state.value = const SyncState();
      // The notes may have moved here from another device without the sign-in, and must not speak for that one.
      if (await _store.main.exists()) await _forgetNotes();
      return;
    }
    final doc = await _store.load();
    if (_closed) return;
    try {
      if (doc.items case final Map m) _notes = _Notes.fromJson(m);
    } catch (e) {
      debugPrint('Sync begins anew: ${e.runtimeType}');
      _notes = _Notes.fresh();
    }
    if (library.lostSince(_notes.state)) {
      // What is missing was lost, not deleted. This has to be known even if the app closes before the first round.
      _notes.joined = false;
      await _quietly(_store.save());
    }
    if (_closed) return;
    _opened = true;
    cloud.pass = pass;
    state.value = SyncState(on: true, email: _notes.email, last: _notes.last);
    _in(const Duration(seconds: 2));
  }

  // ---- The user -------------------------------------------------------------

  /// False when the user refused or it was cancelled.
  @override
  Future<bool> signIn(void Function(SignInTask task) show) async {
    await start();
    if (!_opened) throw state.value.trouble ?? const AppFailure(FailureKind.storage, 'Try again in a moment.');
    final pass = await cloud.signIn(show);
    if (pass == null || _closed) return false;
    _turn++;
    try {
      await _pass.write(pass);
    } on FileSystemException catch (e) {
      cloud.pass = null;
      throw AppFailure(FailureKind.storage, 'The sign-in could not be saved on this device.', e.osError);
    }
    // Known already when Google had only ended the sign-in. Another account is noticed in the first round.
    if (!state.value.on) _notes = _Notes.fresh();
    state.value = SyncState(on: true, last: _notes.last);
    unawaited(now());
    return true;
  }

  @override
  void cancel() => cloud.cancel();

  /// This device stops. Everything stays where it is, here, at Google and on the others.
  @override
  Future<void> signOut() async {
    // First of all: were it still there at the next start, this device would join again.
    try {
      await _pass.forget();
    } on FileSystemException catch (e) {
      throw AppFailure(FailureKind.storage, 'The sign-in could not be removed from this device. Try again in a moment.', e.osError);
    }
    _turn++;
    _quiet();
    _changed = null;
    cloud.pass = null;
    // Without the sign-in nothing in the notes counts, should they not be readable now.
    _opened = true;
    state.value = const SyncState();
    await _forgetNotes();
  }

  void _quiet() {
    for (final t in [_soon, _regular, _noting]) {
      t?.cancel();
    }
    _soon = _regular = _noting = null;
  }

  /// Takes all copies away from Google, and stops here. The others would put theirs back.
  @override
  Future<void> deleteCopies() async {
    if (_deleting) return;
    _deleting = true;
    _turn++; // a round under way ends before its next step
    _quiet();
    try {
      await _running;
      for (var left = await cloud.list(), tries = 0; left.isNotEmpty; left = await cloud.list()) {
        if (tries++ == 5) throw const AppFailure(FailureKind.unknown, 'Another device keeps putting its copy back. Stop there first.');
        for (final f in left) {
          await cloud.delete(f);
        }
      }
      await signOut();
    } finally {
      _deleting = false;
      if (state.value.on) {
        state.value = state.value.copy(busy: false, trouble: state.value.trouble);
        _in(settle);
      }
    }
  }

  Future<void> _forgetNotes() async {
    _notes = _Notes.fresh();
    for (final end in const ['', '.tmp', '.bak']) {
      final f = File('${_store.main.path}$end');
      await _quietly(f.exists().then((there) => there ? f.delete() : f));
    }
  }

  // ---- When -----------------------------------------------------------------

  void _onLibrary() {
    final now = library.shared, before = _seen;
    _seen = now;
    if (_taking || !state.value.on) return;
    if (before != null &&
        identical(now.liked, before.liked) &&
        identical(now.recent, before.recent) &&
        identical(now.tapes, before.tapes) &&
        mapEquals(now.settings, before.settings)) {
      return;
    }
    _changed ??= _now();
    _noting ??= Timer(const Duration(milliseconds: 300), _note);
    // Not for ever: somebody may go on changing things for an hour.
    if (_now().difference(_changed!) < const Duration(minutes: 1) || _soon == null) _in(settle);
  }

  /// Writes down when it was, even without a connection: what was changed later has to win, not what was sent later.
  Future<void> _note() async {
    _noting?.cancel();
    _noting = null;
    if (!_opened || !_notes.joined || !state.value.on || _closed) return;
    final notes = _notes;
    notes.state = notes.state.absorb(library.shared, clock: _now().microsecondsSinceEpoch);
    try {
      // The library first. The other way round, what did not make it to the disk would look deleted after a crash.
      await library.flush();
      if (notes == _notes && !_closed) await _store.save();
    } on AppFailure catch (e) {
      debugPrint('Sync: not noted, ${e.kind.name}');
    }
  }

  void _in(Duration wait) {
    if (_closed || _deleting || !state.value.on || state.value.mustSignIn) return;
    _soon?.cancel();
    _soon = Timer(wait, () {
      _soon = null;
      unawaited(now());
    });
  }

  /// A phone may stop the app at any time once it is out of sight.
  void _onHide() {
    if (_changed == null) return;
    unawaited(_note());
    if (_misses == 0) unawaited(now());
  }

  /// The last chance before the app closes. Never throws, and gives up after [limit]. Nothing happens here any more
  /// afterwards: the library closes next, and what a late round brings would be noted without being in it.
  Future<void> finish(Duration limit) async {
    try {
      if (_changed != null && _opened && state.value.on) {
        await _note();
        if (state.value.trouble == null) await now().timeout(limit, onTimeout: () {});
      }
    } finally {
      _closed = true;
      _quiet();
    }
  }

  /// One round. Never throws: [state] says how it went.
  @override
  Future<void> now() async {
    if (!_opened) await start();
    if (_closed || _deleting || !_opened || !state.value.on) return;
    if (_running case final r?) {
      await r;
      if (_changed == null || _closed || _deleting || !state.value.on) return;
    }
    if (_running != null) return _running;
    final round = _running = _round();
    await round;
  }

  Future<void> _round() async {
    final turn = _turn;
    _soon?.cancel();
    _regular?.cancel();
    _soon = _regular = null;
    state.value = state.value.copy(busy: true, trouble: state.value.mustSignIn ? state.value.trouble : null);
    AppFailure? trouble;
    var left = (newer: false, damaged: false);
    try {
      left = await _exchange(() => turn != _turn || _closed);
      _misses = 0;
    } on _Over {
      // Somebody else's turn.
    } on AppFailure catch (e) {
      trouble = e;
    } catch (e, st) {
      debugPrint('Sync: $e\n$st');
      trouble = const AppFailure(FailureKind.unknown, 'Something went wrong. PhonL tries again by itself.');
    } finally {
      _running = null;
    }
    if (turn != _turn || _closed) {
      if (!_closed && state.value.on) _in(Duration.zero);
      return;
    }
    if (trouble != null) _misses++;
    state.value = state.value.copy(busy: false, trouble: trouble, last: _notes.last, email: _notes.email, newer: left.newer, damaged: left.damaged,
        sure: trouble == null ? true : null);
    if (state.value.mustSignIn) return;
    _regular = Timer(every * pow(2, min(_misses, 4)).toInt(), () => unawaited(now()));
    if (_changed != null && _soon == null && trouble == null) _in(settle);
  }

  // ---- What -----------------------------------------------------------------

  /// Returns whether copies had to be left out.
  Future<({bool newer, bool damaged})> _exchange(bool Function() over) async {
    void check() => over() ? throw const _Over() : null;

    if (_owner == null) {
      final owner = await cloud.owner();
      check();
      _owner = owner.id;
      // What was agreed on with another account says nothing about this one.
      if (_notes.owner != null && _notes.owner != owner.id) _notes = _Notes.fresh();
      _notes
        ..owner = owner.id
        ..email = owner.email;
    }

    final all = (await cloud.list()).where((f) => f.name.startsWith(_name) && f.name.endsWith(_ending)).toList();
    check();
    String mine() => '$_name${_notes.device}$_ending';
    var own = all.where((f) => f.name == mine()).firstOrNull;
    if (own != null && !_notes.wrote.contains(own.md5)) {
      // Somebody else goes by this name: the app's folder was copied to another computer. From here on they are two.
      _notes.device = _Notes.newDevice();
      _notes.wrote = const [];
      own = null;
    }

    var newer = false, damaged = false;
    final seen = <String, String>{}, copies = <SharedState>[], readable = <CloudFile>[];
    final others = all.where((f) => f != own).toList()..sort((a, b) => b.changed.compareTo(a.changed));
    for (final f in others.take(_maxDevices)) {
      if (_notes.joined && _notes.seen[f.id] == f.md5 || _notes.wrote.contains(f.md5)) {
        // Nothing new there, or the very same as here.
        seen[f.id] = f.md5;
        readable.add(f);
        continue;
      }
      if (_damaged[f.id] == f.md5) {
        damaged = true;
        continue;
      }
      try {
        final bytes = await cloud.read(f);
        copies.add(await compute(_unpack, bytes));
        seen[f.id] = f.md5;
        readable.add(f);
      } on NewerCopy {
        newer = true;
      } on FormatException catch (e) {
        debugPrint('Sync: a copy is damaged and was left out: ${e.message}');
        damaged = true;
        _damaged[f.id] = f.md5;
      } on AppFailure catch (e) {
        if (e.cause != 404) rethrow; // taken away since it was listed
      }
      check();
    }

    // From here to the library without a pause: the user may be changing it.
    _changed = null;
    final clock = _now().microsecondsSinceEpoch;
    final theirs = copies.fold(SharedState.empty, (a, b) => a.merge(b));
    final next = _notes.joined
        ? _notes.state.absorb(library.shared, clock: clock).merge(theirs)
        // A device that joins adds what it has, and takes nothing away.
        : _notes.state.merge(theirs).absorb(library.shared, clock: clock, adding: true);
    _taking = true;
    final Future<void> kept;
    try {
      kept = library.takeShared(next.view);
    } finally {
      _taking = false;
    }
    _notes
      ..state = next
      ..joined = true
      ..seen = seen;
    // The library first. The other way round, what came from others and did not make it to the disk would look deleted.
    await kept;
    // Also what the user changed, or a round before this one: a save that failed is not tried again by itself.
    await library.flush();
    check();

    final bytes = await compute(_pack, next), sum = '${md5.convert(bytes)}';
    if (bytes.length > GoogleDrive.maxFile) {
      throw const AppFailure(FailureKind.storage, 'There is too much in your library to sync it.');
    }
    if (own == null || own.md5 != sum) {
      // Noted beforehand: the answer may get lost although the file was written.
      _notes.wrote = [sum, if (own != null) own.md5];
      await _store.save();
      check();
      final file = await cloud.write(mine(), bytes, over: own);
      check();
      // By Google's clock on both sides. What such a device had is in the file just written.
      for (final f in readable) {
        if (file.changed.difference(f.changed) > _forgotten) await _quietly(cloud.delete(f));
      }
      _notes.wrote = [sum];
    }
    _notes.last = _now();
    await _store.save();
    return (newer: newer, damaged: damaged);
  }

  /// Whose account it is, once asked since the app was opened or somebody signed in.
  String? get _owner => _ownerTurn == _turn ? _ownerId : null;
  set _owner(String? id) {
    _ownerId = id;
    _ownerTurn = _turn;
  }

  String? _ownerId;
  int _ownerTurn = -1;

  /// Without anything that would differ from device to device.
  static List<int> _pack(SharedState s) => gzip.encode(utf8.encode(s.encode()));

  static SharedState _unpack(List<int> bytes) {
    final out = _Limited(_maxText);
    try {
      final sink = gzip.decoder.startChunkedConversion(out);
      for (var at = 0; at < bytes.length; at += 16384) {
        sink.add(bytes.sublist(at, min(at + 16384, bytes.length)));
      }
      sink.close();
      return SharedState.decode(utf8.decode(out.bytes.takeBytes()));
    } on NewerCopy {
      rethrow;
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('${e.runtimeType}');
    }
  }

  static Future<void> _quietly(Future<void> f) async {
    try {
      await f;
    } catch (e) {
      debugPrint('Sync: ${e.runtimeType}');
    }
  }

  void dispose() {
    _closed = true;
    _quiet();
    _life?.dispose();
    library.removeListener(_onLibrary);
    cloud.close();
    state.dispose();
  }
}

/// The user has signed out or in again meanwhile.
class _Over implements Exception {
  const _Over();
}

/// Refuses what would fill the memory once unpacked.
class _Limited implements Sink<List<int>> {
  _Limited(this.max);
  final int max;
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> data) {
    if (bytes.length + data.length > max) throw const FormatException('too large');
    bytes.add(data);
  }

  @override
  void close() {}
}

/// What this device remembers between two rounds.
class _Notes {
  _Notes({required this.device, required this.state});
  factory _Notes.fresh() => _Notes(device: newDevice(), state: SharedState.empty);

  String device;

  /// What was agreed on last. What differs in the library has been changed by the user since.
  SharedState state;

  /// False until the first round, and after the library was damaged.
  bool joined = false;

  /// The sums of this device's file: the last one, and the one it may have been replaced with.
  List<String> wrote = const [];

  /// The files of the others by id, as they were when they were last read.
  Map<String, String> seen = const {};
  String? owner, email;
  DateTime? last;

  static String newDevice() {
    final random = Random.secure();
    return [for (var i = 0; i < 12; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  Map<String, Object?> toJson() => {
        'device': device,
        'joined': joined,
        'wrote': wrote,
        'seen': seen,
        'owner': owner,
        'email': email,
        'last': last?.millisecondsSinceEpoch,
        'state': state.encode(),
      };

  factory _Notes.fromJson(Map<Object?, Object?> j) => _Notes(device: j['device']! as String, state: SharedState.decode(j['state']! as String))
    ..joined = j['joined']! as bool
    ..wrote = (j['wrote']! as List).cast<String>().toList()
    ..seen = (j['seen']! as Map).cast<String, String>()
    ..owner = j['owner'] as String?
    ..email = j['email'] as String?
    ..last = j['last'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['last']! as int);
}
