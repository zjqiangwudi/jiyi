import 'support/signed_in.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/main.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/screens/checkin_editor.dart';
import 'package:jiyi_demo/screens/desktop_widgets.dart';
import 'package:jiyi_demo/screens/computer_settings.dart';
import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/services/desktop_widget_bridge.dart';
import 'package:jiyi_demo/services/discover_entry.dart';

class _WidgetComputer extends ComputerService {
  _WidgetComputer(String name)
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-private-token',
        name: name,
      );
  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => DesktopWidgetBridge.platformOverride = true);
  tearDown(() => DesktopWidgetBridge.platformOverride = null);
  const channel = MethodChannel('app.jiyi/platform');
  test(
    'widget feed only includes published card fields, limits and deduplicates entries',
    () {
      final connection = ComputerService(
        baseUrl: 'https://private.example',
        token: 'private-session-token',
        name: 'friend',
      );
      final entry = DiscoverEntry(
        id: 'circle-id',
        author: '朋友',
        own: false,
        route: HikeRecord(
          id: 'published',
          title: '山间漫步',
          startedAt: DateTime(2026),
          description: 'SHOULD-NOT-LEAVE-THE-APP',
          points: [
            GeoSample(
              latitude: 31.123456789,
              longitude: 121.987654321,
              timestamp: DateTime(2026),
            ),
          ],
        ),
        stops: [
          CheckIn(
            id: 's',
            title: 'PRIVATE-STORY-TEXT',
            note: '未用于桌面展示的文字',
            createdAt: DateTime(2026),
            photoPath: '/app/cache/preview.jpg',
          ),
        ],
        distanceMeters: 2500,
        photoIds: const {},
      );
      final payload = DesktopWidgetBridge.payload(connection, [entry, entry]);
      final encoded = jsonEncode(payload);
      expect(payload['cards'], hasLength(1));
      expect(payload['scope'], DesktopWidgetBridge.scope(connection));
      for (final secret in [
        'private-session-token',
        'private.example',
        'SHOULD-NOT-LEAVE-THE-APP',
        'PRIVATE-STORY-TEXT',
        '31.123456789',
        '121.987654321',
      ]) {
        expect(encoded, isNot(contains(secret)));
      }
      expect(
        (payload['cards'] as List).single['photoPath'],
        '/app/cache/preview.jpg',
      );
      expect(DesktopWidgetBridge.payload(null, [entry])['cards'], isEmpty);
      final many = [
        for (var i = 0; i < 20; i++)
          DiscoverEntry(
            id: 'entry-$i',
            author: '朋友',
            own: false,
            route: entry.route,
            stops: entry.stops,
            distanceMeters: 2500,
            photoIds: const {},
          ),
      ];
      expect(
        DesktopWidgetBridge.payload(connection, many)['cards'],
        hasLength(12),
      );
    },
  );
  test('widget actions reject unknown destinations and malformed routes', () {
    expect(
      DesktopWidgetAction.parse({'id': 'one', 'destination': 'delete'}),
      isNull,
    );
    expect(
      DesktopWidgetAction.parse({
        'id': 'one',
        'destination': 'route',
        'discoveryId': '../private',
      }),
      isNull,
    );
    expect(
      DesktopWidgetAction.parse({
        'id': 'one',
        'destination': 'start',
      })!.destination,
      'start',
    );
  });
  test(
    'account switching clears in-memory cards before the native scope update finishes',
    () async {
      final dir = await Directory.systemTemp.createTemp('widget-account-');
      final repo = JiyiRepository(directory: dir);
      await repo.initialize();
      final c = AppController(repo)..computer = TestComputer();
      final old = _WidgetComputer('old'), next = _WidgetComputer('new');
      c.computer = old;
      c.discoveries = [
        DiscoverEntry(
          id: 'old-circle',
          author: 'old',
          own: false,
          route: HikeRecord(id: 'r', title: '旧圈子', startedAt: DateTime(2026)),
          stops: [],
          distanceMeters: 0,
          photoIds: const {},
        ),
      ];
      final entered = Completer<void>(), release = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'prepareWidgets') {
              expect(
                (call.arguments as Map)['scope'],
                DesktopWidgetBridge.scope(next),
              );
              entered.complete();
              await release.future;
            }
            return null;
          });
      try {
        final pending = c.setComputer(next, synchronize: false);
        await entered.future;
        expect(c.discoveries, isEmpty);
        release.complete();
        await pending;
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        c.dispose();
        await repo.flush();
        await dir.delete(recursive: true);
      }
    },
  );

  Future<({Directory dir, AppController c})> setup(
    WidgetTester tester, {
    bool shell = true,
    bool active = false,
  }) async {
    late Directory dir;
    late AppController c;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('home-widget-');
      final repo = JiyiRepository(directory: dir);
      await repo.initialize();
      if (active) {
        await repo.saveHike(
          HikeRecord(
            id: 'existing',
            title: '已在徒步',
            startedAt: DateTime(2026),
            status: 'recording',
          ),
        );
      }
      c = AppController(repo)..computer = TestComputer();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      if (!shell) c.dispose();
      var flushed = false;
      Object? failure;
      Future.wait([c.repository.flush(), c.galleryPreferences.flush()]).then(
        (_) => flushed = true,
        onError: (Object e) {
          failure = e;
          flushed = true;
        },
      );
      for (var i = 0; i < 200 && !flushed; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(flushed, true);
      if (failure != null) throw failure!;
      await tester.runAsync(() => dir.delete(recursive: true));
    });
    return (dir: dir, c: c);
  }

  testWidgets(
    'start widget requests permission once and does not create a hike when denied',
    (tester) async {
      var starts = 0, permissions = 0;
      var pending = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'takeWidgetAction' && pending) {
              pending = false;
              return {'id': 'start-once', 'destination': 'start'};
            }
            if (call.method == 'ensureLocationPermission') {
              permissions++;
              return false;
            }
            if (call.method == 'startRecording') starts++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final f = await setup(tester);
      await tester.runAsync(f.c.initialize);
      await tester.pumpWidget(JiyiApp(controller: f.c));
      await tester.pumpAndSettle();
      expect(permissions, 1);
      expect(starts, 0);
      expect(f.c.activeHike, isNull);
      expect(find.textContaining('请允许定位'), findsOneWidget);
    },
  );
  testWidgets(
    'start widget returns to an existing hike instead of starting a duplicate',
    (tester) async {
      var starts = 0;
      var pending = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'takeWidgetAction' && pending) {
              pending = false;
              return {'id': 'open-existing', 'destination': 'start'};
            }
            if (call.method == 'startRecording') starts++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final f = await setup(tester, active: true);
      await tester.runAsync(f.c.initialize);
      await tester.pumpWidget(JiyiApp(controller: f.c));
      await tester.pumpAndSettle();
      expect(starts, 0);
      expect(f.c.activeHike!.id, 'existing');
      expect(find.text('已回到当前徒步，不会重复开始。'), findsOneWidget);
    },
  );
  testWidgets('moment widget opens an unsaved editor directly', (tester) async {
    var pending = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'takeWidgetAction' && pending) {
            pending = false;
            return {'id': 'moment-one', 'destination': 'moment'};
          }
          if (call.method == 'ensureLocationPermission') return false;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final f = await setup(tester);
    await tester.runAsync(f.c.initialize);
    final before = f.c.checkIns.length;
    await tester.pumpWidget(JiyiApp(controller: f.c));
    await tester.pumpAndSettle();
    expect(find.byType(CheckInEditor), findsOneWidget);
    expect(f.c.checkIns.length, before);
  });
  testWidgets(
    'start widget begins exactly one recording after location permission is granted',
    (tester) async {
      var pending = true, starts = 0;
      String? recordingId;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'takeWidgetAction' && pending) {
              pending = false;
              return {'id': 'start-permitted', 'destination': 'start'};
            }
            if (call.method == 'ensureLocationPermission') return true;
            if (call.method == 'startRecording') {
              starts++;
              recordingId = (call.arguments as Map)['id'] as String;
            }
            if (call.method == 'snapshot' && recordingId != null) {
              return {
                'id': recordingId,
                'status': 'recording',
                'startedAt': DateTime.now().toUtc().toIso8601String(),
                'points': [],
                'elapsedSeconds': 0,
                'serviceRunning': true,
              };
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final f = await setup(tester);
      await tester.runAsync(f.c.initialize);
      await tester.pumpWidget(JiyiApp(controller: f.c));
      await tester.pump();
      for (
        var i = 0;
        i < 200 && find.text('已开始徒步记录。').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(starts, 1);
      expect(f.c.activeHike?.id, recordingId);
      expect(find.text('已开始徒步记录。'), findsOneWidget);
    },
  );
  testWidgets(
    'all three widget options remain available when pinning is unsupported',
    (tester) async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'pinHomeWidget') {
              calls.add((call.arguments as Map)['kind'] as String);
              return false;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final f = await setup(tester, shell: false);
      await tester.pumpWidget(
        MaterialApp(home: DesktopWidgetsPage(controller: f.c)),
      );
      await tester.pumpAndSettle();
      expect(find.text('添加开始徒步组件'), findsOneWidget);
      expect(find.text('添加记一刻组件'), findsOneWidget);
      await tester.tap(find.text('添加开始徒步组件'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('添加发现组件'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加发现组件'));
      await tester.pumpAndSettle();
      expect(calls, ['start', 'discovery']);
      expect(find.textContaining('长按桌面空白处 → 小组件'), findsOneWidget);
    },
  );

  testWidgets(
    'anonymous widget start opens login before requesting GPS permission',
    (tester) async {
      var pending = true, permissions = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'takeWidgetAction' && pending) {
              pending = false;
              return {'id': 'anonymous-start', 'destination': 'start'};
            }
            if (call.method == 'ensureLocationPermission') {
              permissions++;
              return true;
            }
            return null;
          });
      final f = await setup(tester);
      await tester.runAsync(f.c.initialize);
      f.c.computer = null;
      await tester.pumpWidget(JiyiApp(controller: f.c));
      await tester.pumpAndSettle();
      expect(find.byType(ComputerSettings), findsOneWidget);
      expect(permissions, 0);
      expect(f.c.activeHike, isNull);
    },
  );

  testWidgets(
    'long-press shortcut routes to widget pin confirmation without starting a hike',
    (tester) async {
      var pending = true, pins = 0, starts = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'takeWidgetAction' && pending) {
              pending = false;
              return {'id': 'shortcut-add', 'destination': 'widget_discovery'};
            }
            if (call.method == 'startRecording') starts++;
            if (call.method == 'pinHomeWidget') {
              expect((call.arguments as Map)['kind'], 'discovery');
              pins++;
              return true;
            }
            return null;
          });
      final f = await setup(tester);
      await tester.runAsync(f.c.initialize);
      await tester.pumpWidget(JiyiApp(controller: f.c));
      await tester.pumpAndSettle();
      expect(find.byType(DesktopWidgetsPage), findsOneWidget);
      expect(pins, 1);
      expect(starts, 0);
    },
  );
}
