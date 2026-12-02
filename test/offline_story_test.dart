import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/services/discover_entry.dart';
import 'package:jiyi_demo/services/follow_feedback.dart';
import 'package:jiyi_demo/services/offline_route_store.dart';
import 'package:jiyi_demo/services/route_export.dart';
import 'package:jiyi_demo/services/route_follow.dart';
import 'package:jiyi_demo/services/share_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final epoch = DateTime.utc(2026, 11, 5);
  GeoSample fix(
    int second, {
    double accuracy = 5,
    String provider = 'gps',
    int segment = 0,
  }) => GeoSample(
    latitude: 30,
    longitude: 120 + second * .00001,
    timestamp: epoch.add(Duration(seconds: second)),
    accuracy: accuracy,
    provider: provider,
    segment: segment,
  );
  HikeRecord route() => HikeRecord(
    id: 'walk',
    title: '山路 <秋>&风',
    startedAt: epoch,
    description: '两处看点',
    difficulty: '适中',
    terrain: '土路',
    transport: '公交到入口',
    supplies: '自带水',
    coverCheckInId: 'second',
    storyOrder: ['second', 'first'],
    points: [
      fix(0),
      fix(60),
      fix(120),
      fix(150, segment: 1),
      fix(180, segment: 1),
    ],
  );
  List<CheckIn> stops() => [
    CheckIn(
      id: 'first',
      title: '先拍的',
      note: '一',
      createdAt: epoch,
      routeId: 'walk',
    ),
    CheckIn(
      id: 'second',
      title: '推荐封面',
      note: '二',
      createdAt: epoch.add(const Duration(minutes: 2)),
      routeId: 'walk',
    ),
  ];

  test(
    'route story metadata roundtrips and sorting never rewrites recorded times',
    () async {
      final original = route();
      final restored = HikeRecord.fromJson(original.toJson());
      expect(restored.description, '两处看点');
      expect(restored.copyWith(title: '新名').terrain, '土路');
      expect(restored.copyWith(coverCheckInId: null).coverCheckInId, isNull);
      final ordered = restored.orderedStops(stops());
      expect(ordered.map((s) => s.id), ['second', 'first']);
      expect(ordered.first.createdAt, stops()[1].createdAt);
      final payload = await ShareService.publicPayload(
        restored,
        stops(),
        hideEndpoints: false,
      );
      expect((payload['stories'] as List).map((s) => s['title']), [
        '推荐封面',
        '先拍的',
      ]);
      expect(payload['coverStoryIndex'], 0);
      final noStories = await ShareService.publicPayload(
        restored,
        stops(),
        hideEndpoints: false,
        includeStories: false,
      );
      expect(noStories.containsKey('coverStoryIndex'), isFalse);
      expect(noStories['transport'], '公交到入口');
    },
  );

  test(
    'legacy and multi-photo check-ins deduplicate and survive serialization',
    () {
      final legacy = stops().first.copyWith(photoPath: '/first.jpg');
      final many = legacy.copyWith(photoPaths: ['/first.jpg', '/second.jpg']);
      expect(many.allPhotoPaths, ['/first.jpg', '/second.jpg']);
      expect(CheckIn.fromJson(many.toJson()).allPhotoPaths, [
        '/first.jpg',
        '/second.jpg',
      ]);
      expect(legacy.allPhotoPaths, ['/first.jpg']);
    },
  );

  test(
    'GPX preserves segments, escapes XML, and does not invent shared timestamps',
    () {
      final gpx = RouteExport.gpx(route());
      expect('<trkseg>'.allMatches(gpx), hasLength(2));
      expect(gpx, contains('山路 &lt;秋&gt;&amp;风'));
      expect(gpx, contains('<time>2026-11-05'));
      final shared = HikeRecord(
        id: 'shared',
        title: '参考',
        startedAt: epoch,
        points: [
          fix(0, provider: 'shared-geometry'),
          fix(60, provider: 'shared-geometry'),
        ],
      );
      expect(RouteExport.gpx(shared), isNot(contains('<time>')));
    },
  );

  test(
    'explicit offline snapshot survives reopening and failed update keeps prior download',
    () async {
      final temp = await Directory.systemTemp.createTemp('jiyi-offline-story-');
      addTearDown(() => temp.delete(recursive: true));
      final photo = File('${temp.path}/source.jpg');
      await photo.writeAsBytes([1, 2, 3, 4]);
      final stop = stops().first.copyWith(photoPath: photo.path);
      final entry = DiscoverEntry(
        id: '../../public-id',
        author: '朋友',
        own: true,
        route: route(),
        stops: [stop],
        distanceMeters: 123,
        photoIds: {'first': 'public-photo-id'},
      );
      final directory = Directory('${temp.path}/offline');
      await OfflineRouteStore(directory).save(entry);
      await photo.delete();
      final reopened = await OfflineRouteStore(directory).load();
      expect(reopened, hasLength(1));
      expect(reopened.single.own, isFalse);
      expect(reopened.single.photoIds, isEmpty);
      expect(
        await File(reopened.single.stops.single.photoPath!).readAsBytes(),
        [1, 2, 3, 4],
      );
      expect(reopened.single.route.description, '两处看点');
      await expectLater(
        OfflineRouteStore(
          directory,
        ).save(entry, loadMissingPhoto: (_) async => null),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        (await OfflineRouteStore(directory).load()).single.distanceMeters,
        123,
      );
      await OfflineRouteStore(directory).remove(entry.id);
      expect(await OfflineRouteStore(directory).load(), isEmpty);
      expect(await directory.exists(), isTrue);
    },
  );

  test(
    'follow feedback ignores drift, repeated fixes and bad accuracy then alerts once',
    () {
      final state = FollowFeedback();
      final plan = RouteFollowService.buildPlan(route());
      FollowNotice? observe(
        int second,
        double distance, {
        double accuracy = 5,
      }) => state.observe(
        plan: plan,
        location: fix(second, accuracy: accuracy),
        progress: FollowProgress(
          distanceToRoute: distance,
          alongMeters: 50,
          totalMeters: 300,
        ),
        walkedMeters: 50,
      );
      expect(observe(0, 90, accuracy: 100), isNull);
      expect(observe(1, 90), isNull);
      expect(observe(1, 90), isNull);
      expect(observe(10, 90), isNull);
      expect(observe(21, 90), FollowNotice.offRoute);
      expect(observe(30, 90), isNull);
      expect(observe(31, 10), isNull);
      expect(observe(41, 10), FollowNotice.backOnRoute);
      expect(observe(51, 10), isNull);
    },
  );

  test(
    'arrival requires real walked progress and never fires at a loop departure',
    () {
      final state = FollowFeedback();
      final plan = RouteFollowService.buildPlan(route());
      FollowNotice? observe(int second, double walked) => state.observe(
        plan: plan,
        location: fix(second),
        progress: const FollowProgress(
          distanceToRoute: 5,
          alongMeters: 298,
          totalMeters: 300,
        ),
        walkedMeters: walked,
      );
      expect(observe(0, 0), isNull);
      expect(observe(15, 0), isNull);
      expect(observe(30, 280), isNull);
      expect(observe(40, 290), FollowNotice.arrived);
      expect(observe(50, 300), isNull);
    },
  );

  test(
    'checkpoints persist only selected source text and position; hints debounce and deduplicate photos',
    () {
      final point = CheckIn(
        id: 'lookout',
        title: '林间看点',
        note: '不进入跟走计划的文字',
        photoPath: '/private.jpg',
        location: fix(20),
        createdAt: epoch,
        routeId: 'walk',
      );
      final duplicatePhoto = CheckIn(
        id: 'lookout-photo2',
        title: point.title,
        note: '',
        location: point.location,
        createdAt: epoch,
        routeId: 'walk',
      );
      final unrelated = CheckIn(
        id: 'unrelated',
        title: '另一条路线',
        note: '',
        location: fix(20),
        createdAt: epoch,
        routeId: 'other',
      );
      final plan = RouteFollowService.buildPlan(
        route(),
        stops: [point, duplicatePhoto, unrelated],
      );
      expect(plan.checkpoints, hasLength(1));
      final restored = FollowPlan.fromJson(plan.toJson());
      expect(restored.checkpoints.single.title, '林间看点');
      expect(plan.toJson().toString(), isNot(contains('/private.jpg')));
      expect(plan.toJson().toString(), isNot(contains(point.note)));
      final feedback = FollowFeedback();
      expect(
        feedback.nearbyCheckpoint(restored, fix(20, accuracy: 100)),
        isNull,
      );
      expect(feedback.nearbyCheckpoint(restored, fix(20)), isNull);
      expect(feedback.nearbyCheckpoint(restored, fix(20)), isNull);
      expect(feedback.nearbyCheckpoint(restored, fix(23)), isNull);
      expect(feedback.nearbyCheckpoint(restored, fix(26)), '林间看点');
      expect(feedback.nearbyCheckpoint(restored, fix(35)), isNull);
      feedback.reset();
      expect(feedback.nearbyCheckpoint(restored, fix(40)), isNull);
      expect(feedback.nearbyCheckpoint(restored, fix(46)), '林间看点');
    },
  );
}
