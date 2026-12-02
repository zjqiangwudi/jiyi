import '../models.dart';

/// A selected, server-sanitized circle snapshot; never a private record mirror.
class DiscoverEntry {
  const DiscoverEntry({
    required this.id,
    required this.author,
    required this.own,
    required this.route,
    required this.stops,
    required this.distanceMeters,
    required this.photoIds,
    this.revision = 1,
    this.commentCount = 0,
    this.ascentMeters,
    this.publishedAt,
  });
  final String id;
  final String author;
  final bool own;
  final HikeRecord route;
  final List<CheckIn> stops;
  final double distanceMeters;
  final Map<String, String> photoIds;
  final int revision, commentCount;
  final double? ascentMeters;
  final DateTime? publishedAt;

  static DiscoverEntry fromJson(
    Map<String, dynamic> json,
    Map<String, String> photos,
  ) {
    final payload = Map<String, dynamic>.from(json['payload'] as Map);
    final id = 'discovery-${json['id']}';
    final points = <GeoSample>[];
    for (final (segment, raw) in (payload['segments'] as List).indexed) {
      for (final coordinate in raw as List) {
        final p = GeoSample(
          latitude: (coordinate[1] as num).toDouble(),
          longitude: (coordinate[0] as num).toDouble(),
          timestamp: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          segment: segment,
          provider: 'shared-geometry',
        );
        final displayed = GeoSample(
          latitude: p.latitude,
          longitude: p.longitude,
          timestamp: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          segment: segment,
          provider: p.provider,
        );
        points.add(displayed);
      }
    }
    final stops = <CheckIn>[];
    final photoIds = <String, String>{};
    for (final (index, raw) in (payload['stories'] as List? ?? []).indexed) {
      final story = Map<String, dynamic>.from(raw as Map);
      final coordinate = story['coordinate'] as List?;
      if (story['photoId'] is String) {
        photoIds['$id-story-$index'] = story['photoId'] as String;
      }
      stops.add(
        CheckIn(
          id: '$id-story-$index',
          title: story['title'] as String? ?? '沿途瞬间',
          note: story['note'] as String? ?? '',
          photoPath: photos[story['photoId']],
          location: coordinate == null
              ? null
              : GeoSample(
                  latitude: (coordinate[1] as num).toDouble(),
                  longitude: (coordinate[0] as num).toDouble(),
                  timestamp: DateTime.fromMillisecondsSinceEpoch(
                    0,
                    isUtc: true,
                  ),
                  provider: 'shared-geometry',
                ),
          createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          routeId: id,
        ),
      );
    }
    return DiscoverEntry(
      id: json['id'] as String,
      author: json['author'] as String? ?? '圈内成员',
      own: json['own'] == true,
      route: HikeRecord(
        id: id,
        title:
            json['title'] as String? ?? payload['title'] as String? ?? '圈内路线',
        startedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        points: points,
        elapsedSeconds: (payload['elapsedSeconds'] as num?)?.toInt() ?? 0,
        description: payload['description'] as String? ?? '',
        difficulty: payload['difficulty'] as String? ?? '',
        terrain: payload['terrain'] as String? ?? '',
        transport: payload['transport'] as String? ?? '',
        supplies: payload['supplies'] as String? ?? '',
        coverCheckInId:
            payload['coverStoryIndex'] is int &&
                (payload['coverStoryIndex'] as int) >= 0 &&
                (payload['coverStoryIndex'] as int) < stops.length
            ? stops[payload['coverStoryIndex'] as int].id
            : null,
      ),
      stops: stops,
      distanceMeters: (payload['distanceMeters'] as num?)?.toDouble() ?? 0,
      photoIds: photoIds,
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      commentCount: (json['commentCount'] as num?)?.toInt() ?? 0,
      ascentMeters: (payload['ascentMeters'] as num?)?.toDouble(),
      publishedAt: json['publishedAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              ((json['publishedAt'] as num) * 1000).round(),
            )
          : null,
    );
  }
}
