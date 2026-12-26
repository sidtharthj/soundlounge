/// The real [SystemPort]: file dialogs, clipboard and the browser.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../bring/list_files.dart';
import '../bring/wanted.dart';
import '../core/models.dart';
import '../data/app_folder.dart';
import '../data/local_library.dart';
import '../source/youtube_source.dart';
import 'app.dart';

class DeviceSystem implements SystemPort {
  const DeviceSystem();

  @override
  bool get hasHaptics => Platform.isAndroid;

  @override
  Future<List<String>> pickAudio() async {
    final picked = await FilePicker.pickFiles(dialogTitle: 'Add music', type: FileType.audio);
    final out = <String>[];
    for (final f in picked) {
      final path = f.path;
      if (path != null && !_pathsExpire) {
        out.add(path);
        continue;
      }
      out.add(await _keepCopy(f));
      await _dropPickerCopy(path);
    }
    return out;
  }

  /// Android hands over a copy in its cache, which it may clear at any time. The macOS sandbox only
  /// lets the app read a chosen file until it quits.
  static final _pathsExpire = Platform.isAndroid || Platform.isMacOS;

  /// The picker's cached copy would only take up space twice. The user's own file is never touched.
  Future<void> _dropPickerCopy(String? path) async {
    if (path == null || !Platform.isAndroid) return;
    try {
      if (p.isWithin((await getTemporaryDirectory()).path, path)) await File(path).delete();
    } on FileSystemException {
      // The system clears its cache by itself.
    }
  }

  /// Copies a picked file into the app's own storage, or finds the copy made before.
  Future<String> _keepCopy(PlatformFile f) async {
    final dir = Directory(p.join((await appFolder()).path, LocalLibrary.importedFolder));
    await dir.create(recursive: true);
    final name = p.basename(f.name).replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
    final size = await f.length();
    var file = File(p.join(dir.path, name));
    for (var i = 2; await file.exists(); i++) {
      if (size != null && await file.length() == size) return file.path;
      file = File(p.join(dir.path, '${p.basenameWithoutExtension(name)} ($i)${p.extension(name)}'));
    }
    final part = File('${file.path}.part');
    try {
      await f.readAsByteStream().cast<List<int>>().pipe(part.openWrite());
      return (await part.rename(file.path)).path;
    } on FileSystemException catch (e) {
      if (await part.exists()) await part.delete();
      throw AppFailure(FailureKind.storage, 'There is not enough space to add ${f.name}.', e);
    }
  }

  @override
  Future<bool> saveText(String name, String text) async =>
      await FilePicker.saveFile(fileName: name, bytes: utf8.encode(text), mimeType: 'application/json') != null;

  @override
  Future<String?> pickText() async {
    final f = await FilePicker.pickFile(dialogTitle: 'Choose a backup');
    return f == null ? null : readSmallText(f.readAsByteStream());
  }

  static const _maxListFile = 200 * 1024 * 1024;

  @override
  Future<List<WantedList>?> pickLists() async {
    final f = await FilePicker.pickFile(dialogTitle: 'Choose a playlist file');
    if (f == null) return null;
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final part in f.readAsByteStream()) {
        bytes.add(part);
        if (bytes.length > _maxListFile) throw const AppFailure(FailureKind.storage, 'That file is too large.');
      }
    } on FileSystemException catch (e) {
      throw AppFailure(FailureKind.storage, 'That file could not be read.', e.osError);
    } finally {
      await _dropPickerCopy(f.path);
    }
    // A whole archive takes a moment, which must not hold up the screen or the music.
    return compute(_readLists, (f.name, bytes.takeBytes()));
  }

  static List<WantedList> _readLists((String, Uint8List) file) => readLists(file.$1, file.$2);

  /// Only the two pages a sign-in can be on, whatever the services answer.
  @override
  Future<bool> openSignIn(Uri page) async {
    final host = page.host;
    if (!page.isScheme('https') || page.userInfo.isNotEmpty) return false;
    if (host != 'google.com' && !host.endsWith('.google.com') && host != 'accounts.spotify.com') return false;
    try {
      return await launchUrl(page, mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    }
  }

  /// A library can hold links that came with somebody else's tape, and the app links to nothing but YouTube.
  @override
  Future<bool> openLink(Uri link) async {
    if (!isYouTubePage(link)) return false;
    try {
      return await launchUrl(link, mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> copy(String text) => Clipboard.setData(ClipboardData(text: text));

  @override
  Future<String?> paste() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text;
}
