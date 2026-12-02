import 'support/signed_in.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show SemanticsAction, SemanticsActionEvent;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/widgets/hike_title_dialog.dart';
import 'package:jiyi_demo/widgets/hold_to_finish_button.dart';

Widget _host(Future<void> Function() finish) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 130,
        child: HoldToFinishButton(onComplete: finish),
      ),
    ),
  ),
);

/// Hold the repository's existing serialized writes at initialize(), before
/// their mutations run, to reproduce overlapping UI and native GPS updates.
class _HeldRepository extends JiyiRepository {
  _HeldRepository({required super.directory});
  Completer<void>? hold;
  int updates = 0;
  int _expectedUpdates = 0;
  Completer<void>? _queued;

  @override
  Future<void> initialize() async {
    await super.initialize();
    await hold?.future;
  }

  Future<void> waitForUpdates(int count) {
    if (updates >= count) return Future.value();
    _expectedUpdates = count;
    _queued = Completer<void>();
    return _queued!.future;
  }

  @override
  Future<void> updateHike(String id, HikeRecord Function(HikeRecord) update) {
    final pending = super.updateHike(id, update);
    updates++;
    if (updates >= _expectedUpdates && _queued != null) {
      _queued!.complete();
      _queued = null;
    }
    return pending;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tap and early release cancel; full hold ends once while busy', (
    tester,
  ) async {
    var finishes = 0;
    final pending = Completer<void>();
    await tester.pumpWidget(
      _host(() async {
        finishes++;
        await pending.future;
      }),
    );
    final button = find.byType(HoldToFinishButton);
    await tester.tap(button);
    await tester.pump(const Duration(seconds: 2));
    expect(finishes, 0);
    var gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    expect(finishes, 0);
    await gesture.up();
    await tester.pump(const Duration(seconds: 2));
    expect(finishes, 0);
    gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1499));
    expect(finishes, 0);
    // Completion is delivered on the first rendered frame at/after 1.5 s.
    await tester.pump(const Duration(milliseconds: 17));
    expect(finishes, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(finishes, 1);
    await gesture.up();
    pending.complete();
    await tester.pumpAndSettle();
    expect(finishes, 1);
  });

  testWidgets('leaving the button and pointer cancellation discard progress', (
    tester,
  ) async {
    var finishes = 0;
    await tester.pumpWidget(_host(() async => finishes++));
    final center = tester.getCenter(find.byType(HoldToFinishButton));
    var gesture = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await gesture.moveBy(const Offset(200, 0));
    await gesture.moveTo(center);
    await tester.pump(const Duration(seconds: 2));
    expect(finishes, 0);
    await gesture.up();
    gesture = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await gesture.cancel();
    await tester.pump(const Duration(seconds: 2));
    expect(finishes, 0);
  });

  testWidgets('reduced motion never shortens the 1.5 second safety hold', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    var finishes = 0;
    await tester.pumpWidget(_host(() async => finishes++));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldToFinishButton)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1499));
    expect(finishes, 0);
    await tester.pump(const Duration(milliseconds: 17));
    expect(finishes, 1);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('backgrounding or hiding the map cancels a hold', (tester) async {
    var finishes = 0;
    var enabled = true;
    late StateSetter change;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            change = setState;
            return TickerMode(
              enabled: enabled,
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 130,
                    child: HoldToFinishButton(
                      onComplete: () async => finishes++,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    final button = find.byType(HoldToFinishButton);
    var gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await gesture.up();
    expect(finishes, 0);
    gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    change(() => enabled = false);
    await tester.pump();
    change(() => enabled = true);
    await tester.pump(const Duration(seconds: 2));
    await gesture.up();
    expect(finishes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assistive activation asks before ending; unmount is safe', (
    tester,
  ) async {
    var finishes = 0;
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(_host(() async => finishes++));
      void activate() {
        final node = tester.getSemantics(find.byType(HoldToFinishButton));
        tester.binding.performSemanticsAction(
          SemanticsActionEvent(
            viewId: tester.view.viewId,
            nodeId: node.id,
            type: SemanticsAction.tap,
          ),
        );
      }

      activate();
      await tester.pumpAndSettle();
      expect(find.text('结束这次徒步？'), findsOneWidget);
      await tester.tap(find.text('继续徒步'));
      await tester.pumpAndSettle();
      expect(finishes, 0);
      activate();
      await tester.pumpAndSettle();
      await tester.tap(find.text('结束并保存'));
      await tester.pumpAndSettle();
      expect(finishes, 1);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(HoldToFinishButton)),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpWidget(const SizedBox());
      await gesture.up();
      await tester.pump(const Duration(seconds: 2));
      expect(finishes, 1);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('hike name dialog validates and returns a trimmed custom name', (
    tester,
  ) async {
    String? name;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                name = await showHikeTitleDialog(
                  context,
                  initialTitle: '11月5日的徒步',
                  starting: true,
                );
              },
              child: const Text('命名'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  ');
    await tester.tap(find.text('开始记录'));
    await tester.pumpAndSettle();
    expect(find.text('请给这次徒步起个名字'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  周末龙山环线  ');
    await tester.tap(find.text('开始记录'));
    await tester.pumpAndSettle();
    expect(name, '周末龙山环线');
    expect(tester.takeException(), isNull);
  });

  test('custom names survive GPS snapshots, finish and reopening', () async {
    final temp = await Directory.systemTemp.createTemp('jiyi-hike-name-');
    addTearDown(() => temp.delete(recursive: true));
    Map<String, dynamic>? snapshot;
    var starts = 0;
    const channel = MethodChannel('app.jiyi/platform');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'ensureLocationPermission') return true;
          if (call.method == 'startRecording') {
            starts++;
            snapshot = {
              'id': (call.arguments as Map)['id'],
              'status': 'recording',
              'startedAt': '2026-11-05T08:00:00Z',
              'points': [],
              'elapsedSeconds': 0,
              'serviceRunning': true,
            };
          }
          if (call.method == 'stopRecording') {
            snapshot = {
              ...snapshot!,
              'status': 'stopped',
              'serviceRunning': false,
            };
          }
          if (call.method == 'snapshot') return snapshot;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final controller = AppController(JiyiRepository(directory: temp));
    await controller.initialize();
    controller.computer = TestComputer();
    await expectLater(controller.startHike(title: '  '), throwsStateError);
    expect(starts, 0);
    await controller.startHike(title: '  周末龙山环线  ');
    final id = controller.activeHike!.id;
    expect(controller.activeHike!.title, '周末龙山环线');
    await controller.renameHike(id, '雨后的山路');
    snapshot = {...snapshot!, 'elapsedSeconds': 20};
    await controller.syncTracking();
    expect(controller.activeHike!.title, '雨后的山路');
    final finished = await controller.finishHike();
    expect(finished!.title, '雨后的山路');
    await controller.renameHike(id, '龙山散步 · 完成');
    await controller.repository.flush();
    controller.dispose();
    final reopened = AppController(JiyiRepository(directory: temp));
    addTearDown(reopened.dispose);
    await reopened.initialize();
    expect(reopened.routeById(id)!.title, '龙山散步 · 完成');
    expect(reopened.routeById(id)!.endedAt, isNotNull);
  });

  test(
    'queued GPS and rename updates retain both fresh tracking and names',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'jiyi-hike-write-race-',
      );
      addTearDown(() => temp.delete(recursive: true));
      Map<String, dynamic>? snapshot;
      const channel = MethodChannel('app.jiyi/platform');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'ensureLocationPermission') return true;
            if (call.method == 'startRecording') {
              snapshot = {
                'id': (call.arguments as Map)['id'],
                'status': 'recording',
                'startedAt': '2026-11-05T08:00:00Z',
                'points': [],
                'elapsedSeconds': 0,
                'serviceRunning': true,
              };
            }
            if (call.method == 'snapshot') return snapshot;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final repository = _HeldRepository(directory: temp);
      final controller = AppController(repository);
      await controller.initialize();
      controller.computer = TestComputer();
      await controller.startHike(title: '开始的名字');
      final id = controller.activeHike!.id;
      final points = [
        GeoSample(
          latitude: 30,
          longitude: 120,
          timestamp: DateTime.utc(2026, 11, 5, 8),
        ),
        GeoSample(
          latitude: 30,
          longitude: 120.001,
          timestamp: DateTime.utc(2026, 11, 5, 8, 1),
        ),
      ];
      // A rename requested while a GPS write is queued must not replace its
      // freshly appended points or paused state with an earlier route copy.
      repository.hold = Completer<void>();
      final trackingWrite = repository.updateHike(
        id,
        (current) => current.copyWith(
          points: points,
          elapsedSeconds: 60,
          status: 'paused',
        ),
      );
      final rename = controller.renameHike(id, '山间午后');
      repository.hold!.complete();
      repository.hold = null;
      await Future.wait([trackingWrite, rename]);
      expect(controller.routeById(id)!.points.length, 2);
      expect(controller.routeById(id)!.status, 'paused');
      expect(controller.routeById(id)!.title, '山间午后');

      // Conversely a native snapshot already in flight must preserve a name
      // saved ahead of it in the same queue, even though it read older state.
      final end = GeoSample(
        latitude: 30,
        longitude: 120.002,
        timestamp: DateTime.utc(2026, 11, 5, 8, 2),
      );
      snapshot = {
        ...snapshot!,
        'points': [...points, end].map((point) => point.toJson()).toList(),
        'elapsedSeconds': 120,
        'status': 'stopped',
        'serviceRunning': false,
      };
      repository.hold = Completer<void>();
      final queued = repository.waitForUpdates(repository.updates + 2);
      final renameAgain = controller.renameHike(id, '山间午后 · 完成');
      final gps = controller.syncTracking();
      await queued;
      repository.hold!.complete();
      repository.hold = null;
      await Future.wait([renameAgain, gps]);
      await repository.flush();
      expect(controller.routeById(id)!.title, '山间午后 · 完成');
      expect(controller.routeById(id)!.points.length, 3);
      expect(controller.routeById(id)!.elapsedSeconds, 120);
      expect(controller.routeById(id)!.status, 'stopped');
      controller.dispose();
      final reopened = JiyiRepository(directory: temp);
      await reopened.initialize();
      final saved = reopened.hikes.firstWhere((route) => route.id == id);
      expect(saved.title, '山间午后 · 完成');
      expect(saved.points.length, 3);
      expect(saved.status, 'stopped');
      expect(saved.endedAt, isNotNull);
    },
  );
}
