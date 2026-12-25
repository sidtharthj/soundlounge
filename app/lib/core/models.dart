/// Plain immutable data shared by every layer. JSON maps are the storage format.
library;

class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.duration,
    this.album,
    this.artUrl,
    this.link,
    this.license,
  });

  /// Global id, `<source>:<native id>`: `youtube:VIDEOID` or `file:<hash>`.
  final String id;
  String get source => id.substring(0, id.indexOf(':'));
  String get nativeId => id.substring(id.indexOf(':') + 1);
  bool get isYouTube => source == 'youtube';
  bool get isFile => source == 'file';

  /// False for songs saved by earlier versions, which had more services.
  bool get isKnown => isYouTube || isFile;

  /// Public page of the track, shown as the credit. For `file:` tracks, the absolute path.
  final String? link;
  final String? license;
  final String title;
  final String artist;
  final Duration duration;
  final String? album;
  final String? artUrl;

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'ms': duration.inMilliseconds,
        if (album != null) 'album': album,
        if (artUrl != null) 'art': artUrl,
        if (link != null) 'link': link,
        if (license != null) 'license': license,
      };

  factory Track.fromJson(Map<String, Object?> j) => Track(
        id: j['id']! as String,
        title: j['title']! as String,
        artist: j['artist']! as String,
        duration: Duration(milliseconds: (j['ms']! as num).toInt()),
        album: j['album'] as String?,
        artUrl: j['art'] as String?,
        link: j['link'] as String?,
        license: j['license'] as String?,
      );

  @override
  bool operator ==(Object other) => other is Track && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

/// An ordinary playlist: any number of songs, no limits.
class Playlist {
  const Playlist({required this.id, required this.title, required this.createdAt, this.tracks = const []});
  final String id;
  final String title;
  final DateTime createdAt;
  final List<Track> tracks;
  Duration get length => tracks.fold(Duration.zero, (t, x) => t + x.duration);
  Playlist copyWith({String? title, List<Track>? tracks}) =>
      Playlist(id: id, createdAt: createdAt, title: title ?? this.title, tracks: tracks ?? this.tracks);
}

enum TapeSide { a, b }

/// A mixtape: fixed length, two sides, each side holds half the tape.
class Mixtape {
  const Mixtape({
    required this.id,
    required this.title,
    required this.createdAt,
    this.note = '',
    this.labelColor = 0,
    this.minutes = 60,
    this.sideA = const [],
    this.sideB = const [],
  });

  final String id;
  final String title;
  final String note;

  /// Index into the label palette defined by the theme.
  final int labelColor;

  /// 60 or 90.
  final int minutes;
  final List<Track> sideA;
  final List<Track> sideB;
  final DateTime createdAt;

  Duration get sideLength => Duration(minutes: minutes ~/ 2);
  List<Track> side(TapeSide s) => s == TapeSide.a ? sideA : sideB;
  Duration used(TapeSide s) => side(s).fold(Duration.zero, (t, x) => t + x.duration);
  Duration left(TapeSide s) => sideLength - used(s);
  bool fits(Track t, TapeSide s) => t.duration > Duration.zero && t.duration <= left(s);

  Mixtape copyWith({
    String? title,
    String? note,
    int? labelColor,
    List<Track>? sideA,
    List<Track>? sideB,
  }) =>
      Mixtape(
        id: id,
        createdAt: createdAt,
        minutes: minutes,
        title: title ?? this.title,
        note: note ?? this.note,
        labelColor: labelColor ?? this.labelColor,
        sideA: sideA ?? this.sideA,
        sideB: sideB ?? this.sideB,
      );
}

enum FailureKind {
  offline,
  needsVerification,
  unavailable,
  blocked,
  rateLimited,
  badLink,
  storage,
  unknown,
}

/// The only error type that crosses a layer boundary.
class AppFailure implements Exception {
  const AppFailure(this.kind, this.message, [this.cause]);
  final FailureKind kind;

  /// One plain sentence, ready to show to the user.
  final String message;
  final Object? cause;
  @override
  String toString() => 'AppFailure(${kind.name}): $message${cause == null ? '' : ' [$cause]'}';
}
