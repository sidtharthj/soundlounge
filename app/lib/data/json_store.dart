import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/models.dart';

/// What [JsonStore.load] found. [clean] is false when the main file was missing, damaged or
/// replaced by a fallback, so callers know the contents may be older than what is on disk.
typedef LoadedDocument = ({Object? items, bool clean});

/// One JSON document on disk: `{"version": 1, "items": ...}`.
///
/// A save writes `<name>.json.tmp`, moves the current file to `<name>.json.bak` and moves the new
/// one into place. A crash at any step leaves at least one complete file, and [load] looks for them
/// in the order main, tmp, bak. Files that do not make sense are renamed to
/// `<name>.corrupt-<time>.json`, never deleted.
///
/// Saves run one at a time. Every [save] made while one is waiting shares that one write.
class JsonStore {
  JsonStore(Directory dir, this.name, this._snapshot, {required this.isValid})
      : _dir = dir.path,
        main = File(p.join(dir.path, '$name.json'));

  static const schemaVersion = 1;

  final String _dir;
  final String name;
  final File main;
  final Object Function() _snapshot;

  /// Whether [load] found the document gone or damaged, or took an older copy. A new library has none, so that alone
  /// does not say that something was lost.
  bool lost = false;

  /// Checks the overall shape of `items`; single bad entries are the caller's business.
  final bool Function(Object? items) isValid;

  File get _tmp => File('${main.path}.tmp');
  File get _bak => File('${main.path}.bak');

  Completer<void>? _waiting;
  Future<void>? _draining;
  bool _unsaved = false;
  static int _asideCount = 0;

  Future<LoadedDocument> load() async {
    final doc = await _load();
    lost = !doc.clean;
    return doc;
  }

  Future<LoadedDocument> _load() async {
    for (final file in [main, _tmp, _bak]) {
      try {
        if (!await file.exists()) continue;
        final doc = jsonDecode(utf8.decode(await readFile(file)));
        if (doc is! Map || doc['version'] is! int || (doc['version'] as int) > schemaVersion) {
          throw const FormatException('unknown document version');
        }
        final items = doc['items'];
        if (!isValid(items)) throw const FormatException('unexpected document shape');
        return (items: items, clean: identical(file, main));
      } on AppFailure {
        rethrow; // Good data may be in there, so it is neither set aside nor replaced by an older copy.
      } catch (_) {
        await setAside(file);
      }
    }
    return (items: null, clean: false);
  }

  /// Keeps an unreadable file under another name so that later saves cannot overwrite it.
  Future<void> setAside(File file, {bool copy = false}) async {
    final target = _spare('corrupt');
    try {
      copy ? await file.copy(target) : await file.rename(target);
    } on FileSystemException {
      // Nothing more can be done, and startup must go on.
    }
  }

  String _spare(String why) =>
      p.join(_dir, '$name.$why-${DateTime.now().microsecondsSinceEpoch}-${_asideCount++}.json');

  /// Keeps the document under another name for good, so that [load] finds nothing any more. What [load] prefers
  /// goes last: cut short, it still finds that and not an older copy. Returns false when it is not done yet.
  Future<bool> retire() async {
    try {
      for (final file in [_bak, _tmp, main]) {
        if (await file.exists()) await renameFile(file, _spare('moved'));
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Completes when the current state is on disk. Throws [AppFailure] when it could not be written.
  Future<void> save() {
    _unsaved = true;
    final waiting = _waiting ??= Completer<void>();
    _draining ??= _drain();
    return waiting.future;
  }

  /// Waits for running saves and tries once more if the last one failed.
  Future<void> flush() async {
    if (_draining != null) await _draining;
    if (_unsaved) await save();
  }

  Future<void> _drain() async {
    await Future<void>.value(); // changes made in the same turn go into one write
    while (_waiting != null) {
      final job = _waiting!;
      _waiting = null;
      try {
        _unsaved = false;
        await _write(utf8.encode(jsonEncode({'version': schemaVersion, 'items': _snapshot()})));
        job.complete();
      } catch (e) {
        _unsaved = true;
        job.completeError(AppFailure(FailureKind.storage,
            'Your changes could not be saved. Check that this device has free space.', e));
      }
    }
    _draining = null;
  }

  Future<void> _write(List<int> bytes) async {
    await main.parent.create(recursive: true);
    await _tmp.writeAsBytes(bytes, flush: true);
    if (await main.exists()) await renameFile(main, _bak.path);
    await renameFile(_tmp, main.path);
  }
}

/// Renames over an existing target. Virus scanners and indexers on Windows can hold a fresh file for
/// a moment, so a refusal is tried again a few times.
Future<void> renameFile(File from, String to) async {
  for (var attempt = 0;; attempt++) {
    try {
      await from.rename(to);
      return;
    } on FileSystemException {
      if (attempt == 5) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 10 << attempt));
    }
  }
}

/// Virus scanners and backup programs can hold a file for a moment.
Future<List<int>> readFile(File file) async {
  for (var attempt = 0;; attempt++) {
    try {
      return await file.readAsBytes();
    } on FileSystemException catch (e) {
      if (attempt == 6) {
        throw AppFailure(FailureKind.storage,
            'Your library could not be opened. Another program may be using it. Try again in a moment.', e);
      }
      await Future<void>.delayed(Duration(milliseconds: 20 << attempt));
    }
  }
}
