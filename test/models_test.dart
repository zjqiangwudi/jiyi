import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final origin = DateTime.utc(2026, 11, 4);
  GeoSample point(
    double longitude,
    int seconds, {
    int segment = 0,
    double? altitude,
    double? accuracy,
    double latitude = 30,
  }) => GeoSample(
    latitude: latitude,
    longitude: longitude,
    timestamp: origin.add(Duration(seconds: seconds)),
    segment: segment,
    altitude: altitude,
    accuracy: accuracy,
  );
  HikeRecord hike(List<GeoSample> points) =>
      HikeRecord(id: 'hike', title: '测试路线', startedAt: origin, points: points);

  test('distance never connects across a pause segment', () {
    final first = point(120, 0);
    final second = point(120.001, 60);
    final resumed = point(120.1, 180, segment: 1);
    final end = point(120.101, 240, segment: 1);
    final actual = hike([first, second, resumed, end]).distanceMeters;
    expect(
      actual,
      closeTo(
        HikeRecord.between(first, second) + HikeRecord.between(resumed, end),
        0.01,
      ),
    );
    expect(actual, lessThan(200));
  });

  test('bad coordinates and poor accuracy do not invent distance', () {
    final points = [
      point(120, 0),
      point(120.001, 60, latitude: 120),
      point(120.2, 120, accuracy: 500),
      point(120.3, 180),
    ];
    expect(points[1].valid, isFalse);
    expect(hike(points).distanceMeters, 0);
  });

  test('isolated speed outlier is rejected without adding a giant jump', () {
    final actual = hike([
      point(120, 0),
      point(130, 10),
      point(120.001, 60),
    ]).distanceMeters;
    expect(actual, inInclusiveRange(90, 100));
  });

  test('altitude remains unknown when no altitude was measured', () {
    expect(
      hike([
        point(120, 0),
        point(120.001, 60),
        point(120.002, 120),
      ]).ascentMeters,
      isNull,
    );
  });

  test('sub-meter altitude noise is not accumulated as climbing', () {
    final samples = List.generate(
      20,
      (i) => point(120 + i / 10000, i * 20, altitude: i.isEven ? 100 : 100.5),
    );
    expect(hike(samples).ascentMeters, 0);
  });

  test(
    'JSON round trip preserves unknown altitude, segment and privacy data',
    () {
      final source = CheckIn(
        id: 'one',
        title: '树影',
        note: '沿途故事',
        createdAt: origin,
        routeId: 'hike',
        location: point(120, 1, segment: 2),
      );
      final restored = CheckIn.fromJson(source.toJson());
      expect(restored.toJson(), source.toJson());
      expect(restored.location!.altitude, isNull);
      expect(restored.location!.segment, 2);
      final record = hike([source.location!]).copyWith(status: 'paused');
      expect(HikeRecord.fromJson(record.toJson()).toJson(), record.toJson());
      expect(record.isActive, isTrue);
    },
  );
  group('local repository', () {
    late Directory temporary;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp(
        'jiyi_repository_test_',
      );
    });
    tearDown(() async {
      final tempRoot = await Directory.systemTemp.resolveSymbolicLinks();
      final target = await temporary.resolveSymbolicLinks();
      if (!target.startsWith(
        '$tempRoot${Platform.pathSeparator}jiyi_repository_test_',
      )) {
        throw StateError('Unexpected temporary test directory: $target');
      }
      await Directory(target).delete(recursive: true);
    });

    CheckIn memory(String id) =>
        CheckIn(id: id, title: id, note: '私人记录', createdAt: origin);

    test(
      'concurrent saves survive reopening without losing a record',
      () async {
        final repository = JiyiRepository(directory: temporary);
        await repository.initialize();
        await Future.wait(
          List.generate(8, (i) => repository.saveCheckIn(memory('saved-$i'))),
        );
        final reopened = JiyiRepository(directory: temporary);
        await reopened.initialize();
        expect(
          reopened.checkIns.where((p) => p.id.startsWith('saved-')).length,
          8,
        );
        expect(reopened.hikes.single.isDemo, isTrue);
        expect(reopened.hikes.single.distanceMeters, closeTo(3719.6, 1));
        expect(reopened.hikes.single.ascentMeters, isNull);
      },
    );

    test(
      'recovery never replaces the good backup with a broken primary',
      () async {
        final repository = JiyiRepository(directory: temporary);
        await repository.initialize();
        await repository.saveCheckIn(memory('first'));
        await repository.saveCheckIn(memory('second'));
        final primary = File(
          '${repository.directoryPath}${Platform.pathSeparator}records.json',
        );
        await primary.writeAsString('{interrupted write');
        final recovered = JiyiRepository(directory: temporary);
        await recovered.initialize();
        expect(recovered.recoveryMessage, isNotNull);
        expect(recovered.checkIns.any((p) => p.id == 'first'), isTrue);
        await recovered.saveCheckIn(memory('after-recovery'));
        await primary.writeAsString('{interrupted again');
        final recoveredAgain = JiyiRepository(directory: temporary);
        await recoveredAgain.initialize();
        expect(recoveredAgain.checkIns.any((p) => p.id == 'first'), isTrue);
      },
    );

    test(
      'deleting a route keeps its photographs as independent memories',
      () async {
        final repository = JiyiRepository(directory: temporary);
        await repository.initialize();
        final id = repository.hikes.single.id;
        final checkInIds = repository.checkIns.map((p) => p.id).toSet();
        await repository.deleteHike(id, deleteMoments: false);
        final reopened = JiyiRepository(directory: temporary);
        await reopened.initialize();
        expect(reopened.hikes, isEmpty);
        expect(reopened.checkIns.map((p) => p.id).toSet(), checkInIds);
        expect(reopened.checkIns.every((p) => p.routeId == null), isTrue);
      },
    );
  });
}
