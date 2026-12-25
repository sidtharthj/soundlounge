import 'package:soundlounge/core/models.dart';

Track track(String id, {int seconds = 180, String? title, String artist = 'Artist', String? link}) =>
    Track(id: id, title: title ?? 'Song $id', artist: artist, duration: Duration(seconds: seconds), link: link);
