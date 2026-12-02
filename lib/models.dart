import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

const _unchanged = Object();

double? _finiteNumber(dynamic value) {
  final number = value is num ? value.toDouble() : double.tryParse('$value');
  return number != null && number.isFinite ? number : null;
}

DateTime _date(dynamic value) {
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true);
  }
  return DateTime.parse(value as String).toUtc();
}

/// A source position in WGS84. Unknown altitude is deliberately null, not zero.
class GeoSample {
  const GeoSample({
    required this.latitude,
    required this.longitude,
    this.altitude,
    this.accuracy,
    this.altitudeAccuracy,
    required this.timestamp,
    this.provider = 'gps',
    this.segment = 0,
  });

  final double latitude;
  final double longitude;
  final double? altitude;
  final double? accuracy;
  final double? altitudeAccuracy;
  final DateTime timestamp;
  final String provider;

  /// Incremented when a paused recording resumes. Segments never join for stats.
  final int segment;

  bool get valid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  LatLng get latLng => LatLng(latitude, longitude);

  factory GeoSample.fromJson(Map<String, dynamic> json) => GeoSample(
    latitude: _finiteNumber(json['latitude']) ?? double.nan,
    longitude: _finiteNumber(json['longitude']) ?? double.nan,
    altitude: _finiteNumber(json['altitude']),
    accuracy: _finiteNumber(json['accuracy']),
    altitudeAccuracy: _finiteNumber(json['altitudeAccuracy']),
    timestamp: _date(json['timestamp']),
    provider: json['provider'] as String? ?? 'gps',
    segment: (json['segment'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'latitude': latitude.isFinite ? latitude : null,
    'longitude': longitude.isFinite ? longitude : null,
    'altitude': _finiteNumber(altitude),
    'accuracy': _finiteNumber(accuracy),
    'altitudeAccuracy': _finiteNumber(altitudeAccuracy),
    'timestamp': timestamp.toUtc().toIso8601String(),
    'provider': provider,
    'segment': segment,
  };
}

class CheckIn {
  const CheckIn({
    required this.id,
    required this.title,
    required this.note,
    this.photoPath,
    this.photoPaths = const [],
    this.location,
    required this.createdAt,
    this.routeId,
    this.isDemo = false,
  });

  final String id;
  final String title;
  final String note;
  final String? photoPath;
  final List<String> photoPaths;
  List<String> get allPhotoPaths => List.unmodifiable(<String>{
    if (photoPath != null && photoPath!.isNotEmpty) photoPath!,
    ...photoPaths.where((path) => path.isNotEmpty),
  });
  final GeoSample? location;
  final DateTime createdAt;
  final String? routeId;
  final bool isDemo;

  factory CheckIn.fromJson(Map<String, dynamic> json) => CheckIn(
    id: json['id'] as String,
    title: json['title'] as String? ?? '路上的一刻',
    note: json['note'] as String? ?? '',
    photoPath: json['photoPath'] as String?,
    photoPaths: (json['photoPaths'] as List? ?? [])
        .whereType<String>()
        .toList(),
    location: json['location'] is Map
        ? GeoSample.fromJson(Map<String, dynamic>.from(json['location'] as Map))
        : null,
    createdAt: _date(json['createdAt']),
    routeId: json['routeId'] as String?,
    isDemo: json['isDemo'] == true,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'note': note,
    'photoPath': photoPath,
    'photoPaths': allPhotoPaths,
    'location': location?.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'routeId': routeId,
    'isDemo': isDemo,
  };

  CheckIn copyWith({
    String? title,
    String? note,
    Object? photoPath = _unchanged,
    List<String>? photoPaths,
    Object? location = _unchanged,
    Object? routeId = _unchanged,
  }) => CheckIn(
    id: id,
    title: title ?? this.title,
    note: note ?? this.note,
    photoPath: identical(photoPath, _unchanged)
        ? this.photoPath
        : photoPath as String?,
    photoPaths: photoPaths ?? this.photoPaths,
    location: identical(location, _unchanged)
        ? this.location
        : location as GeoSample?,
    createdAt: createdAt,
    routeId: identical(routeId, _unchanged) ? this.routeId : routeId as String?,
    isDemo: isDemo,
  );
}

enum FollowMode { forward, reverse, loop }

class FollowCheckpoint {
  const FollowCheckpoint({
    required this.id,
    required this.title,
    required this.latitude,
    required this.longitude,
  });
  final String id;
  final String title;
  final double latitude;
  final double longitude;
  bool get valid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180;

  factory FollowCheckpoint.fromJson(Map<String, dynamic> json) =>
      FollowCheckpoint(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '沿途看点',
        latitude: _finiteNumber(json['latitude']) ?? double.nan,
        longitude: _finiteNumber(json['longitude']) ?? double.nan,
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'latitude': latitude,
    'longitude': longitude,
  };
}

/// A reference itinerary, never a substitute for actually recorded GPS samples.
class FollowPlan {
  FollowPlan({
    required this.sourceId,
    required this.title,
    required this.mode,
    required List<GeoSample> referencePoints,
    this.startIndex = 0,
    this.reverseLoop = false,
    List<FollowCheckpoint> checkpoints = const [],
  }) : referencePoints = List.unmodifiable(referencePoints),
       checkpoints = List.unmodifiable(checkpoints);

  final String sourceId;
  final String title;
  final FollowMode mode;
  final List<GeoSample> referencePoints;
  final int startIndex;
  final bool reverseLoop;
  final List<FollowCheckpoint> checkpoints;

  bool get hasDiscontinuities => referencePoints.indexed.any(
    (entry) =>
        entry.$1 > 0 &&
        entry.$2.segment != referencePoints[entry.$1 - 1].segment,
  );

  double get distanceMeters {
    double total = 0;
    for (var i = 1; i < referencePoints.length; i++) {
      final a = referencePoints[i - 1], b = referencePoints[i];
      if (a.valid && b.valid && a.segment == b.segment) {
        total += HikeRecord.between(a, b);
      }
    }
    return total;
  }

  String get modeLabel => switch (mode) {
    FollowMode.forward => '正向跟走',
    FollowMode.reverse => '反向跟走',
    FollowMode.loop => reverseLoop ? '环线反向' : '环线顺向',
  };

  factory FollowPlan.fromJson(Map<String, dynamic> value) => FollowPlan(
    sourceId: value['sourceId'] as String? ?? '',
    title: value['title'] as String? ?? '参考路线',
    mode: FollowMode.values.firstWhere(
      (m) => m.name == value['mode'],
      orElse: () => FollowMode.forward,
    ),
    referencePoints: (value['referencePoints'] as List? ?? [])
        .map((p) => GeoSample.fromJson(Map<String, dynamic>.from(p as Map)))
        .toList(),
    startIndex: (value['startIndex'] as num?)?.toInt() ?? 0,
    reverseLoop: value['reverseLoop'] == true,
    checkpoints: (value['checkpoints'] as List? ?? [])
        .whereType<Map>()
        .take(200)
        .map((v) => FollowCheckpoint.fromJson(Map<String, dynamic>.from(v)))
        .where((v) => v.valid)
        .toList(),
  );

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'title': title,
    'mode': mode.name,
    'referencePoints': referencePoints.map((p) => p.toJson()).toList(),
    'startIndex': startIndex,
    'reverseLoop': reverseLoop,
    'checkpoints': checkpoints.map((p) => p.toJson()).toList(),
  };
}

/// Draw only accepted samples and break rather than invent lines through missing fixes.
/// The distance counter below can still join the two good fixes around a rejected spike.
List<List<GeoSample>> acceptedTrackSegments(List<GeoSample> points) {
  final result = <List<GeoSample>>[];
  List<GeoSample>? current;
  GeoSample? anchor;
  for (final point in points) {
    if (!HikeRecord.usableSample(point)) {
      current = null;
      anchor = null;
      continue;
    }
    final last = anchor;
    if (last != null && last.segment == point.segment) {
      if (!(last.provider == 'shared-geometry' &&
          point.provider == 'shared-geometry')) {
        final seconds =
            point.timestamp.difference(last.timestamp).inMilliseconds / 1000;
        if (seconds <= 0) {
          current = null;
          continue;
        }
        if (seconds > 180) {
          current = null;
        } else if (HikeRecord.between(last, point) / seconds > 15) {
          current = null;
          continue;
        }
      }
    } else {
      current = null;
    }
    if (current == null) {
      current = <GeoSample>[];
      result.add(current);
    }
    current.add(point);
    anchor = point;
  }
  return result;
}

class HikeRecord {
  HikeRecord({
    required this.id,
    required this.title,
    required this.startedAt,
    this.endedAt,
    List<GeoSample> points = const [],
    this.elapsedSeconds = 0,
    this.isDemo = false,
    this.status = 'stopped',
    this.followPlan,
    this.description = '',
    this.difficulty = '',
    this.terrain = '',
    this.transport = '',
    this.supplies = '',
    this.coverCheckInId,
    List<String> storyOrder = const [],
  }) : points = List.unmodifiable(points),
       storyOrder = List.unmodifiable(storyOrder);

  final String id;
  final String title;
  final DateTime startedAt;
  final DateTime? endedAt;
  final List<GeoSample> points;
  final int elapsedSeconds;
  final bool isDemo;
  final String status;
  final FollowPlan? followPlan;
  final String description;
  final String difficulty;
  final String terrain;
  final String transport;
  final String supplies;
  final String? coverCheckInId;
  final List<String> storyOrder;

  List<CheckIn> orderedStops(Iterable<CheckIn> stops) {
    final order = {for (final (index, id) in storyOrder.indexed) id: index};
    return stops.toList()..sort((a, b) {
      final rank = (order[a.id] ?? storyOrder.length).compareTo(
        order[b.id] ?? storyOrder.length,
      );
      return rank != 0 ? rank : a.createdAt.compareTo(b.createdAt);
    });
  }

  bool get isActive => status == 'recording' || status == 'paused';

  static double between(GeoSample a, GeoSample b) {
    const radius = 6371008.8;
    final latitude = (b.latitude - a.latitude) * math.pi / 180;
    final longitude = (b.longitude - a.longitude) * math.pi / 180;
    final h =
        math.sin(latitude / 2) * math.sin(latitude / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(longitude / 2) *
            math.sin(longitude / 2);
    return radius *
        2 *
        math.atan2(math.sqrt(h.clamp(0, 1)), math.sqrt((1 - h).clamp(0, 1)));
  }

  static bool usableSample(GeoSample point) =>
      point.valid &&
      (point.accuracy == null ||
          (point.accuracy!.isFinite &&
              point.accuracy! >= 0 &&
              point.accuracy! <= 100));

  /// Recording time excludes explicitly paused intervals.
  double? get averageSpeedKmh =>
      elapsedSeconds > 0 ? distanceMeters * 3.6 / elapsedSeconds : null;

  /// No distance is interpolated across a pause, a long fix gap or bad GPS.
  double get distanceMeters {
    double sum = 0;
    GeoSample? previous;
    for (final point in points) {
      if (!usableSample(point)) {
        previous = null;
        continue;
      }
      final last = previous;
      if (last != null && last.segment == point.segment) {
        if (last.provider == 'shared-geometry' &&
            point.provider == 'shared-geometry') {
          // Public reference geometry does not carry an observed GPS sampling clock.
          sum += between(last, point);
          previous = point;
          continue;
        }
        final seconds =
            point.timestamp.difference(last.timestamp).inMilliseconds / 1000;
        if (seconds <= 0) continue;
        final distance = between(last, point);
        if (seconds <= 180 && distance / seconds <= 15) sum += distance;
        if (seconds <= 180 && distance / seconds > 15) continue;
      }
      previous = point;
    }
    return sum;
  }

  /// A conservative estimate. Three-point median + 3m hysteresis reduce noise.
  double? get ascentMeters {
    final validAltitudes = points
        .where(
          (point) =>
              usableSample(point) &&
              point.altitude != null &&
              point.altitude!.isFinite &&
              point.altitude! >= -500 &&
              point.altitude! <= 9000 &&
              (point.altitudeAccuracy == null ||
                  (point.altitudeAccuracy!.isFinite &&
                      point.altitudeAccuracy! >= 0 &&
                      point.altitudeAccuracy! <= 20)),
        )
        .toList();
    if (validAltitudes.length < 3) return null;
    double gain = 0;
    double? baseline;
    int? segment;
    final window = <double>[];
    for (final point in validAltitudes) {
      if (segment != point.segment) {
        window.clear();
        baseline = null;
        segment = point.segment;
      }
      window.add(point.altitude!);
      if (window.length > 3) window.removeAt(0);
      if (window.length < 3) continue;
      final ordered = [...window]..sort();
      final height = ordered[1];
      if (baseline == null) {
        baseline = height;
        continue;
      }
      final delta = height - baseline;
      if (delta.abs() > 80) {
        baseline = height;
        continue;
      }
      if (delta >= 3) {
        gain += delta;
        baseline = height;
      } else if (delta <= -3) {
        baseline = height;
      }
    }
    return gain;
  }

  factory HikeRecord.fromJson(Map<String, dynamic> json) => HikeRecord(
    id: json['id'] as String,
    title: json['title'] as String? ?? '我的徒步',
    startedAt: _date(json['startedAt']),
    endedAt: json['endedAt'] == null ? null : _date(json['endedAt']),
    points: (json['points'] as List? ?? [])
        .map((p) => GeoSample.fromJson(Map<String, dynamic>.from(p as Map)))
        .toList(),
    elapsedSeconds: math.max(0, (json['elapsedSeconds'] as num?)?.toInt() ?? 0),
    isDemo: json['isDemo'] == true,
    status: json['status'] as String? ?? 'stopped',
    followPlan: json['followPlan'] is Map
        ? FollowPlan.fromJson(
            Map<String, dynamic>.from(json['followPlan'] as Map),
          )
        : null,
    description: json['description'] as String? ?? '',
    difficulty: json['difficulty'] as String? ?? '',
    terrain: json['terrain'] as String? ?? '',
    transport: json['transport'] as String? ?? '',
    supplies: json['supplies'] as String? ?? '',
    coverCheckInId: json['coverCheckInId'] as String?,
    storyOrder: (json['storyOrder'] as List? ?? [])
        .whereType<String>()
        .toList(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'endedAt': endedAt?.toUtc().toIso8601String(),
    'points': points.map((p) => p.toJson()).toList(),
    'elapsedSeconds': elapsedSeconds,
    'isDemo': isDemo,
    'status': status,
    if (followPlan != null) 'followPlan': followPlan!.toJson(),
    'description': description,
    'difficulty': difficulty,
    'terrain': terrain,
    'transport': transport,
    'supplies': supplies,
    if (coverCheckInId != null) 'coverCheckInId': coverCheckInId,
    'storyOrder': storyOrder,
  };

  HikeRecord copyWith({
    String? id,
    String? title,
    DateTime? startedAt,
    Object? endedAt = _unchanged,
    List<GeoSample>? points,
    int? elapsedSeconds,
    bool? isDemo,
    String? status,
    Object? followPlan = _unchanged,
    String? description,
    String? difficulty,
    String? terrain,
    String? transport,
    String? supplies,
    Object? coverCheckInId = _unchanged,
    List<String>? storyOrder,
  }) => HikeRecord(
    id: id ?? this.id,
    title: title ?? this.title,
    startedAt: startedAt ?? this.startedAt,
    endedAt: identical(endedAt, _unchanged)
        ? this.endedAt
        : endedAt as DateTime?,
    points: points ?? this.points,
    elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
    isDemo: isDemo ?? this.isDemo,
    status: status ?? this.status,
    followPlan: identical(followPlan, _unchanged)
        ? this.followPlan
        : followPlan as FollowPlan?,
    description: description ?? this.description,
    difficulty: difficulty ?? this.difficulty,
    terrain: terrain ?? this.terrain,
    transport: transport ?? this.transport,
    supplies: supplies ?? this.supplies,
    coverCheckInId: identical(coverCheckInId, _unchanged)
        ? this.coverCheckInId
        : coverCheckInId as String?,
    storyOrder: storyOrder ?? this.storyOrder,
  );
}
