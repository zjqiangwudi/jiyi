import 'dart:math' as math;

import '../models.dart';
import 'route_follow.dart';

enum FollowNotice { offRoute, backOnRoute, arrived }

/// Debounced feedback based on new, accurate GPS fixes. Never stops recording.
class FollowFeedback {
  String? _source;
  DateTime? _lastFix;
  DateTime? _outsideSince;
  DateTime? _insideSince;
  DateTime? _arrivalSince;
  int _outsideFixes = 0;
  int _insideFixes = 0;
  bool _offRoute = false;
  bool _arrived = false;
  String? _checkpointSource;
  DateTime? _lastCheckpointFix;
  DateTime? _checkpointSince;
  DateTime? _lastCheckpointNotice;
  String? _candidateCheckpoint;
  final Set<String> _visitedCheckpoints = {};

  void reset() {
    _source = null;
    _lastFix = null;
    _outsideSince = null;
    _insideSince = null;
    _arrivalSince = null;
    _outsideFixes = 0;
    _insideFixes = 0;
    _offRoute = false;
    _arrived = false;
    _checkpointSource = null;
    _lastCheckpointFix = null;
    _checkpointSince = null;
    _lastCheckpointNotice = null;
    _candidateCheckpoint = null;
    _visitedCheckpoints.clear();
  }

  /// Two new good fixes near a point over six seconds; each point is announced
  /// once, with at least two minutes between different point announcements.
  String? nearbyCheckpoint(FollowPlan plan, GeoSample location) {
    final source =
        '${plan.sourceId}:${plan.mode}:${plan.startIndex}:${plan.reverseLoop}';
    if (_checkpointSource != source) {
      _checkpointSource = source;
      _lastCheckpointFix = null;
      _checkpointSince = null;
      _lastCheckpointNotice = null;
      _candidateCheckpoint = null;
      _visitedCheckpoints.clear();
    }
    final accuracy = location.accuracy;
    if (!location.valid ||
        accuracy == null ||
        !accuracy.isFinite ||
        accuracy < 0 ||
        accuracy > 30 ||
        location.provider == 'shared-geometry') {
      return null;
    }
    if (_lastCheckpointFix != null &&
        !location.timestamp.isAfter(_lastCheckpointFix!)) {
      return null;
    }
    if (_lastCheckpointFix != null &&
        location.timestamp.difference(_lastCheckpointFix!).inSeconds > 60) {
      _checkpointSince = null;
      _candidateCheckpoint = null;
    }
    _lastCheckpointFix = location.timestamp;
    FollowCheckpoint? nearest;
    var distance = double.infinity;
    for (final point in plan.checkpoints) {
      if (!point.valid || _visitedCheckpoints.contains(point.id)) continue;
      final sample = GeoSample(
        latitude: point.latitude,
        longitude: point.longitude,
        timestamp: location.timestamp,
      );
      final meters = HikeRecord.between(location, sample);
      if (meters < distance) {
        nearest = point;
        distance = meters;
      }
    }
    if (nearest == null || distance > 40) {
      _checkpointSince = null;
      _candidateCheckpoint = null;
      return null;
    }
    if (_candidateCheckpoint != nearest.id) {
      _candidateCheckpoint = nearest.id;
      _checkpointSince = location.timestamp;
      return null;
    }
    if (location.timestamp.difference(_checkpointSince!).inSeconds < 6) {
      return null;
    }
    if (_lastCheckpointNotice != null &&
        location.timestamp.difference(_lastCheckpointNotice!).inSeconds < 120) {
      return null;
    }
    _visitedCheckpoints.add(nearest.id);
    _lastCheckpointNotice = location.timestamp;
    _checkpointSince = null;
    _candidateCheckpoint = null;
    return nearest.title;
  }

  FollowNotice? observe({
    required FollowPlan plan,
    required GeoSample location,
    required FollowProgress progress,
    required double walkedMeters,
  }) {
    final source =
        '${plan.sourceId}:${plan.mode}:${plan.startIndex}:${plan.reverseLoop}';
    if (_source != source) {
      reset();
      _source = source;
    }
    if (!location.valid ||
        !progress.distanceToRoute.isFinite ||
        location.provider == 'shared-geometry' ||
        location.accuracy == null ||
        !location.accuracy!.isFinite ||
        location.accuracy! > 40 ||
        location.accuracy! < 0) {
      return null;
    }
    if (_lastFix != null && !location.timestamp.isAfter(_lastFix!)) return null;
    if (_lastFix != null &&
        location.timestamp.difference(_lastFix!).inSeconds > 60) {
      _outsideSince = null;
      _insideSince = null;
      _arrivalSince = null;
      _outsideFixes = 0;
      _insideFixes = 0;
    }
    _lastFix = location.timestamp;
    final outside =
        progress.distanceToRoute > math.max(60.0, location.accuracy! * 2.5);
    final inside =
        progress.distanceToRoute <= math.max(25.0, location.accuracy! * 1.2);
    if (outside) {
      _insideSince = null;
      _insideFixes = 0;
      _arrivalSince = null;
      _outsideSince ??= location.timestamp;
      _outsideFixes++;
      if (!_offRoute &&
          _outsideFixes >= 3 &&
          location.timestamp.difference(_outsideSince!).inSeconds >= 20) {
        _offRoute = true;
        return FollowNotice.offRoute;
      }
    } else {
      _outsideSince = null;
      _outsideFixes = 0;
      if (inside) {
        _insideSince ??= location.timestamp;
        _insideFixes++;
        if (_offRoute &&
            _insideFixes >= 2 &&
            location.timestamp.difference(_insideSince!).inSeconds >= 10) {
          _offRoute = false;
          return FollowNotice.backOnRoute;
        }
      } else {
        _insideSince = null;
        _insideFixes = 0;
      }
    }
    final atEnd =
        !_offRoute &&
        inside &&
        progress.totalMeters >= 100 &&
        progress.remainingMeters <= 40 &&
        walkedMeters >= math.max(50.0, progress.totalMeters * .7);
    if (atEnd && !_arrived) {
      _arrivalSince ??= location.timestamp;
      if (location.timestamp.difference(_arrivalSince!).inSeconds >= 10) {
        _arrived = true;
        return FollowNotice.arrived;
      }
    } else if (!atEnd) {
      _arrivalSince = null;
    }
    return null;
  }
}
