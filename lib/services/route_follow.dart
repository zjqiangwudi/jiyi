import 'dart:math' as math;

import '../models.dart';

class FollowProgress {
  const FollowProgress({
    required this.distanceToRoute,
    required this.alongMeters,
    required this.totalMeters,
  });
  final double distanceToRoute;
  final double alongMeters;
  final double totalMeters;
  double get remainingMeters => math.max(0, totalMeters - alongMeters);
}

/// Geometry-only guidance. It does not perform turn-by-turn or road routing.
class RouteFollowService {
  static List<List<GeoSample>> _segments(HikeRecord route) {
    return acceptedTrackSegments(
      route.points,
    ).where((p) => p.length >= 2).toList();
  }

  static bool canLoop(HikeRecord route) {
    final segments = acceptedTrackSegments(route.points);
    if (segments.length != 1) return false;
    final points = segments.single;
    if (points.length < 4 ||
        HikeRecord.between(points.first, points.last) > 50) {
      return false;
    }
    var distance = 0.0;
    for (var i = 1; i < points.length; i++) {
      distance += HikeRecord.between(points[i - 1], points[i]);
    }
    return distance >= 100;
  }

  static GeoSample _inSegment(GeoSample point, int segment) => GeoSample(
    latitude: point.latitude,
    longitude: point.longitude,
    timestamp: point.timestamp,
    altitude: point.altitude,
    accuracy: point.accuracy,
    altitudeAccuracy: point.altitudeAccuracy,
    provider: point.provider,
    segment: segment,
  );

  static FollowPlan buildPlan(
    HikeRecord route, {
    FollowMode mode = FollowMode.forward,
    GeoSample? currentLocation,
    int? startIndex,
    bool reverseLoop = false,
    List<CheckIn> stops = const [],
  }) {
    var segments = _segments(route);
    if (segments.isEmpty) throw const FormatException('这条路线没有足够的连续位置点，暂时不能跟走。');
    var selectedIndex = 0;
    if (mode == FollowMode.reverse) {
      segments = segments.reversed.map((p) => p.reversed.toList()).toList();
    } else if (mode == FollowMode.loop) {
      if (!canLoop(route)) {
        throw const FormatException('这条路线不是连续闭合的环线。可以选择正向或反向跟走。');
      }
      final original = segments.single;
      final exactClosed =
          HikeRecord.between(original.first, original.last) < .5;
      final ring = exactClosed
          ? original.sublist(0, original.length - 1)
          : original;
      if (startIndex != null) {
        if (startIndex < 0 || startIndex >= ring.length) {
          throw const FormatException('环线出发点超出路线范围。');
        }
        selectedIndex = startIndex;
      } else if (currentLocation?.valid ?? false) {
        var nearest = double.infinity;
        for (var i = 0; i < ring.length; i++) {
          final distance = HikeRecord.between(currentLocation!, ring[i]);
          if (distance < nearest) {
            nearest = distance;
            selectedIndex = i;
          }
        }
      }
      final order = reverseLoop ? ring.reversed.toList() : [...ring];
      final firstIndex = reverseLoop
          ? ring.length - 1 - selectedIndex
          : selectedIndex;
      if (exactClosed) {
        final rotated = [
          ...order.skip(firstIndex),
          ...order.take(firstIndex),
          order[firstIndex],
        ];
        segments = [rotated];
      } else if (firstIndex == 0) {
        // Retain the recorded small endpoint gap. Never fabricate a connecting edge.
        segments = [order];
      } else {
        segments = [
          order.sublist(firstIndex),
          order.sublist(0, firstIndex + 1),
        ];
      }
    }
    final points = <GeoSample>[];
    for (final (index, segment) in segments.indexed) {
      points.addAll(segment.map((p) => _inSegment(p, index)));
    }
    final base = FollowPlan(
      sourceId: route.id,
      title: route.title,
      mode: mode,
      referencePoints: points,
      startIndex: selectedIndex,
      reverseLoop: reverseLoop,
    );
    final unique = <String>{};
    final checkpoints = <FollowCheckpoint>[];
    for (final stop in route.orderedStops(stops)) {
      final location = stop.location;
      if (stop.routeId != route.id || location == null || !location.valid) {
        continue;
      }
      final key =
          '${stop.title.trim()}:${location.latitude.toStringAsFixed(5)}:${location.longitude.toStringAsFixed(5)}';
      if (!unique.add(key) || progress(base, location).distanceToRoute > 100) {
        continue;
      }
      checkpoints.add(
        FollowCheckpoint(
          id: stop.id,
          title: stop.title,
          latitude: location.latitude,
          longitude: location.longitude,
        ),
      );
      if (checkpoints.length >= 200) break;
    }
    return FollowPlan(
      sourceId: base.sourceId,
      title: base.title,
      mode: base.mode,
      referencePoints: base.referencePoints,
      startIndex: base.startIndex,
      reverseLoop: base.reverseLoop,
      checkpoints: checkpoints,
    );
  }

  static FollowProgress progress(
    FollowPlan plan,
    GeoSample location, {
    double? previousAlongMeters,
  }) {
    final points = plan.referencePoints;
    final candidates = <({double distance, double along})>[];
    var total = 0.0;
    final cos = math.cos(location.latitude * math.pi / 180);
    double wrap(double longitude) => (longitude + 540) % 360 - 180;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      if (!a.valid || !b.valid || a.segment != b.segment) continue;
      final edge = HikeRecord.between(a, b);
      final ax = wrap(a.longitude - location.longitude) * 111320 * cos;
      final ay = (a.latitude - location.latitude) * 111320;
      final bx = wrap(b.longitude - location.longitude) * 111320 * cos;
      final by = (b.latitude - location.latitude) * 111320;
      final dx = bx - ax, dy = by - ay, length = dx * dx + dy * dy;
      final t = length == 0
          ? 0.0
          : (-(ax * dx + ay * dy) / length).clamp(0.0, 1.0);
      final distance = math.sqrt(
        math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2),
      );
      candidates.add((distance: distance, along: total + edge * t));
      total += edge;
    }
    if (candidates.isEmpty || !location.valid) {
      return FollowProgress(
        distanceToRoute: double.infinity,
        alongMeters: 0,
        totalMeters: total,
      );
    }
    candidates.sort((a, b) => a.distance.compareTo(b.distance));
    var nearest = candidates.first;
    if (previousAlongMeters != null) {
      // At a crossing/out-and-back overlap, prefer the nearby continuation of the last match.
      final close =
          candidates.where((c) => c.distance <= nearest.distance + 8).toList()
            ..sort((a, b) {
              final da = (a.along - previousAlongMeters).abs(),
                  db = (b.along - previousAlongMeters).abs();
              if ((da - db).abs() < .01) return b.along.compareTo(a.along);
              return da.compareTo(db);
            });
      nearest = close.first;
    }
    return FollowProgress(
      distanceToRoute: nearest.distance,
      alongMeters: nearest.along,
      totalMeters: total,
    );
  }
}
