import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/services/discover_entry.dart';
import 'package:jiyi_demo/services/route_follow.dart';
import 'package:jiyi_demo/models.dart';

void main() {
  test('discovery geometry remains followable without inventing GPS times', () {
    final entry = DiscoverEntry.fromJson(
      {
        'id': 'remote1',
        'author': '朋友',
        'title': '一圈',
        'own': false,
        'payload': {
          'segments': [
            [
              [120.0, 30.0],
              [120.001, 30.0],
              [120.001, 30.001],
              [120.0, 30.001],
              [120.0, 30.0],
            ],
          ],
          'stories': [
            {
              'title': '远处',
              'note': '可见文字',
              'coordinate': [120.001, 30.001],
              'photoId': 'media-one',
            },
          ],
          'distanceMeters': 415.0,
          'elapsedSeconds': 0,
        },
      },
      {'media-one': '/private/cache/preview.jpg'},
    );
    expect(
      entry.route.points.every((p) => p.provider == 'shared-geometry'),
      isTrue,
    );
    expect(entry.route.points.every((p) => p.timestamp.year == 1970), isTrue);
    expect(entry.stops.single.createdAt.year, 1970);
    expect(entry.photoIds[entry.stops.single.id], 'media-one');
    expect(RouteFollowService.canLoop(entry.route), isTrue);
    final plan = RouteFollowService.buildPlan(
      entry.route,
      mode: FollowMode.loop,
      startIndex: 2,
    );
    expect(plan.referencePoints.first.latitude, 30.001);
    expect(plan.distanceMeters, greaterThan(400));
    expect(
      HikeRecord(
        id: 'actual',
        title: '我的跟走',
        startedAt: DateTime.now(),
        followPlan: plan,
      ).distanceMeters,
      0,
    );
  });
}
