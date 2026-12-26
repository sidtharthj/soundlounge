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

enum TapeSide { a, b }

/// A mixtape: a playlist with two sides. Any number of songs, each at most once on a side.
class Mixtape {
  const Mixtape({
    required this.id,
    required this.title,
    required this.createdAt,
    this.note = '',
    this.labelColor = 0,
    this.sideA = const [],
    this.sideB = const [],
  });

  final String id;
  final String title;
  final String note;

  /// Index into the label palette defined by the theme.
  final int labelColor;
  final List<Track> sideA;
  final List<Track> sideB;
  final DateTime createdAt;

  /// Both sides, in the order they play.
  List<Track> get songs => [...sideA, ...sideB];
  bool get isEmpty => sideA.isEmpty && sideB.isEmpty;
  List<Track> side(TapeSide s) => s == TapeSide.a ? sideA : sideB;

  /// How long a side plays. The user's own files count as nothing until their length is known.
  Duration length(TapeSide s) => _sum(side(s));
  Duration get total => _sum(sideA) + _sum(sideB);

  static Duration _sum(List<Track> l) => l.fold(Duration.zero, (t, x) => t + x.duration);

  /// [songs] over two sides that play about equally long, in the same order. A song that is in there twice is
  /// kept once, at its first place.
  static ({List<Track> a, List<Track> b}) halves(Iterable<Track> songs) {
    final all = {...songs}.toList();
    if (all.length < 2) return (a: List.unmodifiable(all), b: const []);
    final known = [for (final t in all) if (t.duration > Duration.zero) t.duration.inMilliseconds];
    final usual = known.isEmpty ? 1 : known.reduce((x, y) => x + y) ~/ known.length;
    int ms(Track t) => t.duration > Duration.zero ? t.duration.inMilliseconds : usual;
    final whole = all.fold(0, (n, t) => n + ms(t));
    var before = ms(all.first), at = 1, least = (whole - 2 * before).abs();
    for (var i = 2; i < all.length; i++) {
      before += ms(all[i - 1]);
      final off = (whole - 2 * before).abs();
      if (off < least) (at, least) = (i, off);
    }
    return (a: List.unmodifiable(all.sublist(0, at)), b: List.unmodifiable(all.sublist(at)));
  }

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
        title: title ?? this.title,
        note: note ?? this.note,
        labelColor: labelColor ?? this.labelColor,
        sideA: sideA ?? this.sideA,
        sideB: sideB ?? this.sideB,
      );

  Mixtape withSide(TapeSide s, List<Track> songs) => s == TapeSide.a ? copyWith(sideA: songs) : copyWith(sideB: songs);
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
