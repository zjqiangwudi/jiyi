import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/services/route_follow.dart';
import 'package:jiyi_demo/services/share_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final start = DateTime.utc(2026, 11, 5);
  GeoSample point(
    double longitude,
    double latitude,
    int seconds, {
    int segment = 0,
    double? accuracy,
  }) => GeoSample(
    longitude: longitude,
    latitude: latitude,
    timestamp: start.add(Duration(seconds: seconds)),
    segment: segment,
    accuracy: accuracy,
  );
  HikeRecord record(List<GeoSample> points) => HikeRecord(
    id: 'reference',
    title: '山径',
    startedAt: start,
    points: points,
  );
  List<GeoSample> rectangle() => [
    point(120, 30, 0),
    point(120.001, 30, 60),
    point(120.001, 30.001, 120),
    point(120, 30.001, 180),
    point(120, 30, 240),
  ];
  List<List<double>> coordinates(List<GeoSample> points) =>
      points.map((p) => [p.longitude, p.latitude]).toList();

  test(
    'public reference geometry is not filtered by an invented GPS clock',
    () {
      final geometry = <GeoSample>[
        for (final coordinate in [
          [120.0, 30.0],
          [120.01, 30.0],
          [120.01, 30.01],
          [120.0, 30.01],
          [120.0, 30.0],
        ])
          GeoSample(
            latitude: coordinate[1],
            longitude: coordinate[0],
            timestamp: start,
            provider: 'shared-geometry',
          ),
      ];
      final source = record(geometry);
      expect(acceptedTrackSegments(source.points).single.length, 5);
      expect(source.distanceMeters, greaterThan(4000));
      expect(RouteFollowService.canLoop(source), isTrue);
      final plan = RouteFollowService.buildPlan(
        source,
        mode: FollowMode.loop,
        startIndex: 2,
      );
      expect(plan.distanceMeters, closeTo(source.distanceMeters, .01));
      final actual = HikeRecord(
        id: 'actual',
        title: '实际跟走',
        startedAt: start,
        followPlan: plan,
      );
      expect(actual.distanceMeters, 0);
    },
  );

  test(
    'forward and reverse preserve source samples and disconnected segments',
    () {
      final original = record([
        point(120, 30, 0),
        point(120.001, 30, 60),
        point(121, 31, 120, segment: 1),
        point(121.001, 31, 180, segment: 1),
      ]);
      final before = original.toJson();
      final forward = RouteFollowService.buildPlan(original);
      final reverse = RouteFollowService.buildPlan(
        original,
        mode: FollowMode.reverse,
      );
      expect(
        coordinates(reverse.referencePoints),
        coordinates(original.points.reversed.toList()),
      );
      expect(reverse.referencePoints.map((p) => p.segment), [0, 0, 1, 1]);
      expect(forward.distanceMeters, lessThan(200));
      expect(reverse.distanceMeters, closeTo(forward.distanceMeters, .01));
      expect(original.toJson(), before);
      expect(reverse.hasDiscontinuities, isTrue);
    },
  );

  test(
    'a genuine loop rotates to a nearby start and supports either direction',
    () {
      final original = record(rectangle());
      expect(RouteFollowService.canLoop(original), isTrue);
      final plan = RouteFollowService.buildPlan(
        original,
        mode: FollowMode.loop,
        currentLocation: point(120.001, 30.00101, 300),
      );
      expect(plan.startIndex, 2);
      expect(coordinates(plan.referencePoints), [
        [120.001, 30.001],
        [120, 30.001],
        [120, 30],
        [120.001, 30],
        [120.001, 30.001],
      ]);
      final reverse = RouteFollowService.buildPlan(
        original,
        mode: FollowMode.loop,
        startIndex: 2,
        reverseLoop: true,
      );
      expect(coordinates(reverse.referencePoints), [
        [120.001, 30.001],
        [120.001, 30],
        [120, 30],
        [120, 30.001],
        [120.001, 30.001],
      ]);
      expect(plan.distanceMeters, closeTo(original.distanceMeters, .01));
      expect(reverse.distanceMeters, closeTo(plan.distanceMeters, .01));
    },
  );

  test(
    'near-closed loop retains its recorded endpoint gap without drawing a connector',
    () {
      final points = rectangle();
      points[points.length - 1] = point(120.0001, 30, 240);
      final original = record(points);
      final plan = RouteFollowService.buildPlan(
        original,
        mode: FollowMode.loop,
        startIndex: 1,
      );
      expect(plan.hasDiscontinuities, isTrue);
      expect(plan.distanceMeters, closeTo(original.distanceMeters, .01));
      final edges = <String>{};
      String key(GeoSample a, GeoSample b) =>
          '${a.longitude},${a.latitude}:${b.longitude},${b.latitude}';
      for (var i = 1; i < points.length; i++) {
        edges.add(key(points[i - 1], points[i]));
      }
      for (var i = 1; i < plan.referencePoints.length; i++) {
        final a = plan.referencePoints[i - 1], b = plan.referencePoints[i];
        if (a.segment == b.segment) expect(edges, contains(key(a, b)));
      }
    },
  );

  test('open and interrupted routes cannot be silently made into loops', () {
    final open = record([
      point(120, 30, 0),
      point(120.001, 30, 60),
      point(120.002, 30, 120),
      point(120.003, 30, 180),
    ]);
    expect(RouteFollowService.canLoop(open), isFalse);
    expect(
      () => RouteFollowService.buildPlan(open, mode: FollowMode.loop),
      throwsFormatException,
    );
    final split = record([
      point(120, 30, 0),
      point(120.001, 30, 60),
      point(120.001, 30.001, 120, segment: 1),
      point(120, 30.001, 180, segment: 1),
      point(120, 30, 240, segment: 1),
    ]);
    expect(RouteFollowService.canLoop(split), isFalse);
  });

  test('follow plan persists independently of the actual walked record', () {
    final plan = RouteFollowService.buildPlan(
      record(rectangle()),
      mode: FollowMode.reverse,
    );
    final active = HikeRecord(
      id: 'new-walk',
      title: '今天重走',
      startedAt: start,
      followPlan: plan,
      status: 'recording',
    );
    expect(active.points, isEmpty);
    expect(active.distanceMeters, 0);
    final restored = HikeRecord.fromJson(
      active.toJson(),
    ).copyWith(status: 'paused');
    expect(restored.followPlan!.toJson(), plan.toJson());
    expect(restored.points, isEmpty);
    expect(restored.copyWith(followPlan: null).followPlan, isNull);
    final legacy = HikeRecord.fromJson({
      'id': 'old',
      'title': '旧记录',
      'startedAt': start.toIso8601String(),
      'points': [],
    });
    expect(legacy.followPlan, isNull);
  });

  test(
    'nearest route progress is along the polyline, with distance to route',
    () {
      final source = record([point(120, 30, 0), point(120.001, 30, 60)]);
      final plan = RouteFollowService.buildPlan(source);
      final progress = RouteFollowService.progress(
        plan,
        point(120.0005, 30.0001, 90),
      );
      expect(progress.distanceToRoute, closeTo(11.13, .5));
      expect(progress.alongMeters, closeTo(plan.distanceMeters / 2, .5));
      expect(progress.remainingMeters, closeTo(plan.distanceMeters / 2, .5));
    },
  );

  test(
    'out-and-back matching can continue on the return leg rather than jump to outward leg',
    () {
      final source = record([
        point(120, 30, 0),
        point(120.001, 30, 60),
        point(120, 30, 120),
      ]);
      final plan = RouteFollowService.buildPlan(source);
      final progress = RouteFollowService.progress(
        plan,
        point(120.0005, 30, 160),
        previousAlongMeters: plan.distanceMeters * .8,
      );
      expect(progress.alongMeters, closeTo(plan.distanceMeters * .75, .5));
      final turn = RouteFollowService.progress(
        plan,
        point(120.0009, 30, 170),
        previousAlongMeters: plan.distanceMeters * .5,
      );
      expect(turn.alongMeters, closeTo(plan.distanceMeters * .55, .5));
    },
  );

  test(
    'loop and out-and-back mileage sum traveled edges instead of endpoint separation',
    () {
      final loop = record(rectangle());
      expect(HikeRecord.between(loop.points.first, loop.points.last), 0);
      expect(loop.distanceMeters, greaterThan(400));
      final out = record([
        point(120, 30, 0),
        point(120.001, 30, 60),
        point(120, 30, 120),
      ]);
      expect(
        out.distanceMeters,
        closeTo(2 * HikeRecord.between(out.points[0], out.points[1]), .01),
      );
      expect(HikeRecord.between(out.points.first, out.points.last), 0);
    },
  );

  test(
    'share mileage uses the same accepted walked fixes and does not draw bad gaps',
    () async {
      final source = record([
        point(120, 30, 0),
        point(120.001, 30, 60),
        point(130, 30, 65),
        point(120.002, 30, 120),
        point(120.003, 30, 180),
        point(120.004, 30, 600),
        point(120.005, 30, 660),
      ]);
      final payload = await ShareService.publicPayload(
        source,
        [],
        hideEndpoints: false,
        includeStories: false,
      );
      expect(payload['distanceMeters'], closeTo(source.distanceMeters, .01));
      final segments = payload['segments'] as List;
      expect(segments.length, 3);
      expect(
        segments.expand((s) => s as List).every((p) => p[0] < 121),
        isTrue,
      );
      expect((segments[1] as List).first, [120.002, 30]);
    },
  );
}
