import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/main.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/widgets/location_status_strip.dart';
import 'package:jiyi_demo/widgets/map_photo_pin.dart';
import 'package:jiyi_demo/widgets/memory_map.dart';
import 'support/signed_in.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'downwards scrubbing selects the next moment, upwards selects the previous',
    () {
      expect(photoScrubIndex(1, 48, 4), 2);
      expect(photoScrubIndex(1, -48, 4), 0);
      expect(photoScrubIndex(1, 1000, 4), 3);
      expect(photoScrubIndex(1, -1000, 4), 0);
    },
  );
  final time = DateTime.utc(2026, 1, 1);
  GeoSample point(
    double lat,
    double lon,
    int seconds, {
    String provider = 'gps',
    int segment = 0,
  }) => GeoSample(
    latitude: lat,
    longitude: lon,
    timestamp: time.add(Duration(seconds: seconds)),
    accuracy: 5,
    provider: provider,
    segment: segment,
  );
  final haptics = <String>[];
  setUp(() {
    haptics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments as String);
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('app.jiyi/platform'),
          (_) async => null,
        );
  });

  test('average speed uses the walked bends and excludes paused time', () {
    final route = HikeRecord(
      id: 'walk',
      title: '一小段',
      startedAt: time,
      elapsedSeconds: 120,
      status: 'paused',
      points: [point(0, 0, 0), point(0, .001, 60), point(.001, .001, 120)],
    );
    expect(route.distanceMeters, closeTo(222.39, .1));
    expect(route.averageSpeedKmh, closeTo(6.6717, .01));
    expect(route.copyWith(elapsedSeconds: 0).averageSpeedKmh, isNull);
    expect(
      route
          .copyWith(points: [point(0, 0, 0), point(0, .001, 60, segment: 1)])
          .averageSpeedKmh,
      0,
    );
  });

  test(
    'GPS readout distinguishes fresh GPS, network and stale coordinates',
    () {
      final status = <String, dynamic>{
        'permission': 'fine',
        'gpsEnabled': true,
        'sample': point(27, 111, 0).toJson(),
        'ageSeconds': 2,
        'satellitesUsed': 9,
        'satellitesVisible': 18,
      };
      expect(
        LocationReadout.fromStatus(status).label,
        'GPS 良好 · ±5 m · 卫星 9/18',
      );
      expect(
        LocationReadout.fromStatus(status).coordinates,
        contains('111.000000'),
      );
      expect(
        LocationReadout.fromStatus({...status, 'ageSeconds': 80}).label,
        contains('过旧'),
      );
      expect(
        LocationReadout.fromStatus({
          ...status,
          'sample': point(27, 111, 0, provider: 'network').toJson(),
        }).label,
        startsWith('网络定位'),
      );
      final denied = LocationReadout.fromStatus({
        ...status,
        'permission': 'none',
      });
      expect(denied.coordinates, isNot(contains('111.000000')));
      expect(denied.label, contains('未授权'));
    },
  );

  List<CheckIn> stops() => [
    for (var i = 0; i < 3; i++)
      CheckIn(
        id: 'point-$i',
        title: '第${i + 1}刻',
        note: '',
        createdAt: time.add(Duration(minutes: i)),
        location: point(30, 120 + i * .01, i * 60),
      ),
  ];
  Widget host(List<CheckIn> items, ValueChanged<CheckIn> onSelect) =>
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 580,
            child: MemoryMap(
              checkIns: items,
              schematicOnly: true,
              onSelect: onSelect,
            ),
          ),
        ),
      );
  MapPhotoPin pin(WidgetTester tester, int index) =>
      tester.widget<MapPhotoPin>(find.byKey(ValueKey('point-$index')));

  testWidgets(
    'dot tap reveals one photo, second tap opens it, rebuild retains preview',
    (tester) async {
      final selected = <String>[];
      final items = stops();
      await tester.pumpWidget(host(items, (s) => selected.add(s.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收起照片，显示圆点'));
      await tester.pumpAndSettle();
      expect(
        [for (var i = 0; i < 3; i++) pin(tester, i).expanded],
        [false, false, false],
      );
      await tester.tap(find.byKey(const ValueKey('point-1')));
      await tester.pumpAndSettle();
      expect(selected, isEmpty);
      expect(
        [for (var i = 0; i < 3; i++) pin(tester, i).expanded],
        [false, true, false],
      );
      await tester.pumpWidget(host(items, (s) => selected.add(s.id)));
      await tester.pumpAndSettle();
      expect(pin(tester, 1).expanded, isTrue);
      await tester.tap(find.byKey(const ValueKey('point-1')));
      await tester.pumpAndSettle();
      expect(selected, ['point-1']);
    },
  );

  testWidgets(
    'long press scrubs, haptics only on changes and release keeps last photo',
    (tester) async {
      final selected = <String>[];
      await tester.pumpWidget(host(stops(), (s) => selected.add(s.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收起照片，显示圆点'));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('point-0'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(pin(tester, 0).expanded, isTrue);
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(pin(tester, 1).expanded, isTrue);
      expect(pin(tester, 0).expanded, isFalse);
      final count = haptics.length;
      await gesture.moveBy(const Offset(0, 1));
      await tester.pump();
      expect(haptics.length, count);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(pin(tester, 1).expanded, isTrue);
      expect(selected, isEmpty);
      expect(haptics, contains('HapticFeedbackType.selectionClick'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ordinary drag does not activate photo scrubbing', (
    tester,
  ) async {
    await tester.pumpWidget(host(stops(), (_) {}));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起照片，显示圆点'));
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('point-1'))),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    expect(
      [for (var i = 0; i < 3; i++) pin(tester, i).expanded],
      [false, false, false],
    );
    expect(haptics, isEmpty);
  });

  testWidgets(
    'idle map displays position and stops preview when map is hidden',
    (tester) async {
      late Directory directory;
      late AppController controller;
      final preview = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('app.jiyi/platform'), (
            call,
          ) async {
            if (call.method == 'setLocationPreview') {
              preview.add((call.arguments as Map)['enabled'] == true);
            }
            if (call.method == 'locationStatus') {
              return {
                'permission': 'fine',
                'gpsEnabled': true,
                'sample': point(27, 111, 0).toJson(),
                'ageSeconds': 1,
              };
            }
            return null;
          });
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('jiyi-gps-strip-');
        controller = AppController(JiyiRepository(directory: directory));
        await controller.initialize();
        controller.computer = TestComputer();
      });
      try {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: MapHome(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();
        expect(controller.activeHike, isNull);
        expect(find.textContaining('GPS 良好'), findsOneWidget);
        expect(find.textContaining('111.000000'), findsOneWidget);
        expect(preview.last, true);
        await tester.runAsync(
          () => controller.repository.saveHike(
            HikeRecord(
              id: 'paused-walk',
              title: '暂停时也显示定位',
              startedAt: time,
              status: 'paused',
              elapsedSeconds: 123,
            ),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: MapHome(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('平均速度 / km/h'), findsOneWidget);
        expect(find.textContaining('GPS 良好'), findsOneWidget);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MapHome(controller: controller, visible: false),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(preview.last, false);
        await tester.pump(const Duration(seconds: 4));
        expect(preview.last, false);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        await tester.runAsync(() async {
          await controller.repository.flush();
          await directory.delete(recursive: true);
        });
      }
    },
  );
}
