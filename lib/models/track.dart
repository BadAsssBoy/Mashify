import 'package:youtube_explode_dart/youtube_explode_dart.dart';

final _noise = RegExp(
  r'\s*[\(\[][^\)\]]*(official|lyric|video|audio|visuali[sz]er|hd|4k|mv)[^\)\]]*[\)\]]',
  caseSensitive: false,
);

/// The app's own song model. Can be stored locally, separate from the YouTube library.
class Track {
  const Track({required this.id, required this.title, required this.author, this.durationMs});

  final String id;
  final String title;
  final String author;
  final int? durationMs;

  factory Track.fromVideo(Video v) => Track(
        id: v.id.value,
        title: v.title,
        author: v.author,
        durationMs: v.duration?.inMilliseconds,
      );

  factory Track.fromJson(Map<String, dynamic> j) => Track(
        id: j['id'] as String,
        title: j['title'] as String,
        author: (j['author'] as String?) ?? '',
        durationMs: (j['d'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'author': author, 'd': durationMs};

  Duration? get duration => durationMs == null ? null : Duration(milliseconds: durationMs!);

  /// Small thumbnail for lists
  String get thumb => 'https://i.ytimg.com/vi/$id/mqdefault.jpg';

  /// Large artwork for Now Playing (falls back to artFallback)
  String get art => 'https://i.ytimg.com/vi/$id/maxresdefault.jpg';
  String get artFallback => 'https://i.ytimg.com/vi/$id/hqdefault.jpg';

  String get link => 'https://youtu.be/$id';

  /// Title with "(Official Video)", "[Lyrics]" etc. removed
  String get cleanTitle {
    final t = title.replaceAll(_noise, '').trim();
    return t.isEmpty ? title : t;
  }

  String get cleanArtist => author.replaceAll(' - Topic', '').trim();

  @override
  bool operator ==(Object other) => other is Track && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
