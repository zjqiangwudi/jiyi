import 'support/signed_in.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/route_follow.dart';
import 'package:jiyi_demo/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'following starts at zero, preserves plan through GPS updates and reopen',
    () async {
      final temp = await Directory.systemTemp.createTemp('jiyi-follow-flow-');
      addTearDown(() => temp.delete(recursive: true));
      Map<String, dynamic>? snapshot;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('app.jiyi/platform'), (
            call,
          ) async {
            if (call.method == 'ensureLocationPermission') return true;
            if (call.method == 'startRecording') {
              snapshot = {
                'id': (call.arguments as Map)['id'],
                'status': 'recording',
                'startedAt': '2026-11-05T08:00:00Z',
                'points': <Map<String, dynamic>>[],
                'elapsedSeconds': 0,
                'serviceRunning': true,
              };
            }
            if (call.method == 'snapshot') return snapshot;
            return null;
          });
      final controller = AppController(JiyiRepository(directory: temp));
      await controller.initialize();
      controller.computer = TestComputer();
      final source = controller.hikes.firstWhere((r) => r.isDemo);
      final plan = RouteFollowService.buildPlan(
        source,
        mode: FollowMode.reverse,
      );
      await controller.startHike(followPlan: plan);
      expect(controller.activeHike!.points, isEmpty);
      expect(controller.activeHike!.distanceMeters, 0);
      expect(
        controller.activeHike!.followPlan!.referencePoints.first.longitude,
        source.points.last.longitude,
      );
      final now = DateTime.utc(2026, 11, 5, 8);
      final actual = [
        GeoSample(latitude: 30, longitude: 120, timestamp: now),
        GeoSample(
          latitude: 30,
          longitude: 120.001,
          timestamp: now.add(const Duration(seconds: 60)),
        ),
      ];
      snapshot = {
        ...snapshot!,
        'points': actual.map((p) => p.toJson()).toList(),
        'elapsedSeconds': 60,
      };
      await controller.syncTracking();
      expect(controller.activeHike!.distanceMeters, inInclusiveRange(95, 97));
      expect(controller.activeHike!.followPlan!.sourceId, source.id);
      await controller.repository.flush();
      controller.dispose();
      final reopened = AppController(JiyiRepository(directory: temp));
      addTearDown(reopened.dispose);
      await reopened.initialize();
      expect(reopened.activeHike!.followPlan!.mode, FollowMode.reverse);
      expect(reopened.activeHike!.distanceMeters, inInclusiveRange(95, 97));
      expect(
        reopened.activeHike!.followPlan!.referencePoints.length,
        plan.referencePoints.length,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('app.jiyi/platform'),
            null,
          );
    },
  );
}
