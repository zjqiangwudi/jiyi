import 'support/signed_in.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/main.dart';
import 'package:jiyi_demo/screens/route_detail.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/services/discover_entry.dart';

class _Computer extends ComputerService {
  _Computer()
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-session',
        name: 'owner',
      );
  Map? published;
  bool backedUp = false;
  @override
  Future<List<DiscoverEntry>> discoveries(Directory cache) async {
    final rows = await request('/discover') as List;
    return rows
        .map(
          (row) =>
              DiscoverEntry.fromJson(Map<String, dynamic>.from(row as Map), {}),
        )
        .toList();
  }

  @override
  Future<String> backup(HikeRecord route, List<CheckIn> stops) async {
    backedUp = true;
    return 'record-one';
  }

  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    if (path == '/records/status') {
      return backedUp
          ? [
              {
                'localId': 'sample-hike',
                'recordId': 'record-one',
                'visibility': 'private',
                'published': published != null,
                'discoveryId': published == null ? null : 'published-one',
              },
            ]
          : [];
    }
    if (path == '/discover' && method == 'POST') {
      published = json as Map;
      return {'id': 'published-one'};
    }
    if (path == '/discover') {
      return [
        {
          'id': 'published-one',
          'title': '我发布的路线',
          'author': 'owner',
          'own': true,
          'payload': {
            'segments': [
              [
                [120.0, 30.0],
                [120.001, 30.0],
              ],
            ],
            'stories': [],
            'distanceMeters': 96.0,
            'elapsedSeconds': 0,
          },
        },
      ];
    }
    return {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic>? snapshot;
  setUp(() {
    snapshot = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('app.jiyi/platform'), (
          call,
        ) async {
          if (call.method == 'ensureLocationPermission') return true;
          if (call.method == 'startRecording') {
            snapshot = {
              'id': (call.arguments as Map)['id'],
              'status': 'recording',
              'startedAt': DateTime.now().toUtc().toIso8601String(),
              'points': [],
              'elapsedSeconds': 0,
              'serviceRunning': true,
            };
          }
          if (call.method == 'snapshot') return snapshot;
          return null;
        });
  });
  Future<AppController> open(WidgetTester tester) async {
    late Directory temp;
    late AppController c;
    await tester.runAsync(() async {
      temp = await Directory.systemTemp.createTemp('jiyi-interaction-');
      c = AppController(JiyiRepository(directory: temp));
      await c.initialize();
      c.computer = TestComputer();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => c.repository.flush());
      await temp.delete(recursive: true);
    });
    await tester.pumpWidget(JiyiApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    final detail = find.text('看看完整路线与沿途故事 →');
    await tester.ensureVisible(detail);
    await tester.pumpAndSettle();
    await tester.tap(detail);
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets(
    'reverse-follow button returns to actual tracking with zero mileage',
    (tester) async {
      final c = await open(tester);
      final source = c.hikes.firstWhere((r) => r.isDemo);
      final follow = find.text('走这条路线 · 正向 / 反向 / 环线');
      await tester.ensureVisible(follow);
      await tester.tap(follow);
      await tester.pumpAndSettle();
      await tester.tap(find.text('正向走 · 原起点到终点').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('反向走 · 原终点到起点').last);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('开始跟走'));
        for (var i = 0; i < 100 && c.activeHike == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await c.repository.flush();
      });
      await tester.pumpAndSettle();
      expect(c.activeHike!.distanceMeters, 0);
      expect(c.activeHike!.points, isEmpty);
      expect(
        c.activeHike!.followPlan!.referencePoints.first.longitude,
        source.points.last.longitude,
      );
      expect(find.text('实走公里'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'publish action privately backs up then posts selected discovery and refreshes',
    (tester) async {
      final c = await open(tester);
      expect(find.text('发布到发现'), findsNothing);
      expect(find.byTooltip('备份到我的电脑'), findsNothing);
      final source = c.hikes.firstWhere((r) => r.isDemo);
      final own = HikeRecord(
        id: 'own-test',
        title: '自己的路线',
        startedAt: source.startedAt,
        endedAt: DateTime.now(),
        points: source.points,
      );
      await tester.runAsync(() async {
        await c.repository.saveHike(own);
        for (final stop in c.stopsFor(source.id)) {
          await c.repository.saveCheckIn(stop.copyWith(routeId: own.id));
        }
      });
      Navigator.of(tester.element(find.byType(RouteDetail))).push(
        MaterialPageRoute<void>(
          builder: (_) => RouteDetail(route: own, controller: c),
        ),
      );
      await tester.pumpAndSettle();
      final fixed = tester.getCenter(find.text('分享路线'));
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -450),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('分享路线')), fixed);
      expect(find.text('路线长图'), findsOneWidget);
      final computer = _Computer();
      await tester.runAsync(() => c.setComputer(computer, synchronize: false));
      await tester.pumpAndSettle();
      final publish = find.text('发布到发现');
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();
      final boxes = find.byType(CheckboxListTile);
      expect((tester.widget<CheckboxListTile>(boxes.at(1))).value, isFalse);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      for (final box in tester.widgetList<CheckboxListTile>(boxes).skip(1)) {
        expect(box.value, isTrue);
      }
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      for (final box in tester.widgetList<CheckboxListTile>(boxes).skip(1)) {
        expect(box.value, isFalse);
      }
      await tester.tap(boxes.at(1));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('确认发布'));
        for (var i = 0; i < 100 && computer.published == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();
      expect(computer.backedUp, isTrue);
      expect(computer.published!['recordId'], 'record-one');
      expect(computer.published!['selectedCheckInIds'], hasLength(1));
      expect(c.discoverError, isNull);
      expect(c.loadingDiscoveries, isFalse);
      expect(c.discoveries.single.route.title, '我发布的路线');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
