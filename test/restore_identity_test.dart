import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/services/computer_service.dart';

class _OrderedBackup extends ComputerService {
  _OrderedBackup()
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-token',
        name: 'owner',
      );
  @override
  Future<RestoredRecord> restoreRecord(
    String id,
    Directory staging, {
    void Function(int, int)? onProgress,
  }) async {
    final route = HikeRecord(
      id: 'ordered-route',
      title: '整理过顺序的手记',
      startedAt: DateTime.utc(2026),
      endedAt: DateTime.utc(2026, 1, 1, 2),
      storyOrder: ['late', 'early'],
    );
    return RestoredRecord(route, [
      CheckIn(
        id: 'late',
        title: '晚一点',
        note: '',
        createdAt: DateTime.utc(2026, 1, 1, 1),
        routeId: route.id,
      ),
      CheckIn(
        id: 'early',
        title: '早一点',
        note: '',
        createdAt: DateTime.utc(2026),
        routeId: route.id,
      ),
    ]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'restored story order does not falsely mark an unchanged backup as edited',
    () async {
      final dir = await Directory.systemTemp.createTemp('restore-order-');
      final repo = JiyiRepository(directory: dir);
      await repo.initialize();
      final c = AppController(repo)..computer = _OrderedBackup();
      addTearDown(() async {
        c.dispose();
        await dir.delete(recursive: true);
      });
      expect(await c.restoreComputerRecord('server-ordered'), true);
      expect(c.backupLabel(c.routeById('ordered-route')!), '已备份');
      expect(c.needsRouteBackup(c.routeById('ordered-route')!), false);
    },
  );
  test(
    'route delete removes moments and unreferenced files; repeated restore keeps ids',
    () async {
      final dir = await Directory.systemTemp.createTemp('identity-');
      addTearDown(() => dir.delete(recursive: true));
      final repo = JiyiRepository(directory: dir);
      await repo.initialize();
      final source = File('${dir.path}/photo.jpg');
      await source.writeAsBytes([1, 2, 3]);
      final photo = await repo.importPhoto(source.path);
      final route = HikeRecord(
        id: 'own-route',
        title: 'test',
        startedAt: DateTime.utc(2026),
      );
      final stop = CheckIn(
        id: 'stable-moment',
        title: 'same moment',
        note: '',
        createdAt: DateTime.utc(2026),
        routeId: route.id,
        photoPath: photo,
      );
      await repo.saveHike(route);
      await repo.saveCheckIn(stop);
      await repo.deleteHike(route.id);
      expect(repo.checkIns.any((s) => s.id == stop.id), false);
      expect(await File(photo).exists(), false);
      await repo.restoreHike(route, [stop.copyWith(photoPath: source.path)]);
      await repo.deleteHike(route.id, deleteMoments: false);
      await repo.restoreHike(route, [stop.copyWith(photoPath: source.path)]);
      await repo.restoreHike(route, [
        stop.copyWith(photoPath: source.path),
      ], replaceExisting: true);
      expect(repo.checkIns.where((s) => s.id == stop.id), hasLength(1));
      expect(
        repo.checkIns.singleWhere((s) => s.id == stop.id).routeId,
        route.id,
      );
      final reopened = JiyiRepository(directory: dir);
      await reopened.initialize();
      expect(reopened.checkIns.where((s) => s.id == stop.id), hasLength(1));
    },
  );

  test(
    'restoring a colliding legacy id reuses a previously detached stable id',
    () async {
      final dir = await Directory.systemTemp.createTemp('identity-collision-');
      addTearDown(() => dir.delete(recursive: true));
      final repo = JiyiRepository(directory: dir);
      await repo.initialize();
      final baseline = repo.checkIns.length;
      final route = HikeRecord(
        id: 'restored-route',
        title: '恢复的路线',
        startedAt: DateTime.utc(2026),
      );
      final stop = CheckIn(
        id: 'legacy-id',
        title: '沿途',
        note: '',
        createdAt: DateTime.utc(2026),
        routeId: route.id,
      );
      await repo.saveCheckIn(stop.copyWith(routeId: 'another-route'));
      await repo.restoreHike(route, [stop]);
      final stable = repo.checkIns.singleWhere((s) => s.routeId == route.id).id;
      expect(stable, isNot(stop.id));
      await repo.deleteHike(route.id, deleteMoments: false);
      await repo.restoreHike(route, [stop, stop]);
      expect(repo.checkIns, hasLength(baseline + 2));
      expect(
        repo.checkIns.singleWhere((s) => s.routeId == route.id).id,
        stable,
      );
      expect(
        repo.checkIns.singleWhere((s) => s.id == stop.id).routeId,
        'another-route',
      );
    },
  );

  test(
    'recording and rendering accept the same 12 to 15 m/s fixes but retain long gaps',
    () {
      final start = DateTime.utc(2026);
      final points = [
        for (var i = 0; i < 4; i++)
          GeoSample(
            latitude: 0,
            longitude: i * .00012,
            timestamp: start.add(Duration(seconds: i)),
            accuracy: 5,
          ),
      ];
      expect(acceptedTrackSegments(points).single, hasLength(4));
      final after = GeoSample(
        latitude: 0,
        longitude: .0005,
        timestamp: start.add(const Duration(minutes: 7)),
        accuracy: 5,
      );
      expect(acceptedTrackSegments([...points, after]), hasLength(2));
    },
  );
}
