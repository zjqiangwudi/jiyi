import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/screens/computer_settings.dart';
import 'package:jiyi_demo/screens/route_detail.dart';
import 'package:jiyi_demo/services/computer_service.dart';

class _Computer extends ComputerService {
  _Computer()
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-session',
        name: 'owner',
      );

  int logoutCalls = 0;

  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    if (path == '/records/status') return [];
    expect(path, '/logout');
    expect(method, 'POST');
    logoutCalls++;
    return {'ok': true};
  }
}

class _Fixture {
  const _Fixture(this.directory, this.controller, this.route);
  final Directory directory;
  final AppController controller;
  final HikeRecord route;
}

Future<_Fixture> _open(WidgetTester tester) async {
  late Directory directory;
  late AppController controller;
  final route = HikeRecord(
    id: 'own-finished-walk',
    title: '11月4日的徒步',
    startedAt: DateTime.utc(2026, 11, 4, 8),
    endedAt: DateTime.utc(2026, 11, 4, 9),
    elapsedSeconds: 3600,
  );
  await tester.runAsync(() async {
    directory = await Directory.systemTemp.createTemp('jiyi-name-ui-');
    final repository = JiyiRepository(directory: directory);
    await repository.initialize();
    await repository.saveHike(route);
    controller = AppController(repository);
  });
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.runAsync(() async {
      await controller.repository.flush().timeout(const Duration(seconds: 5));
      await directory.delete(recursive: true);
    });
  });
  return _Fixture(directory, controller, route);
}

// Navigator continuations run in the widget test's clock, while disk operations
// need real event-loop time. Advance both until the observable action completes.
Future<void> _finishDiskAction(
  WidgetTester tester,
  bool Function() finished,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (finished()) return;
  }
  fail('The disk-backed UI action did not complete.');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'own finished route can be renamed at 320px and survives reopen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = await _open(tester);
      final controller = fixture.controller;
      await tester.pumpWidget(
        MaterialApp(
          home: RouteDetail(route: fixture.route, controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('修改徒步名称'));
      await tester.pumpAndSettle();
      expect(find.text('修改徒步名称'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.text('保存名称'));
      await tester.pumpAndSettle();
      expect(find.text('请给这次徒步起个名字'), findsOneWidget);
      expect(
        controller.routeById(fixture.route.id)!.title,
        fixture.route.title,
      );

      const title = '周末龙山环线 · 秋天的风';
      await tester.enterText(find.byType(TextField), title);
      await tester.tap(find.text('保存名称'));
      await _finishDiskAction(
        tester,
        () => find.text('名称已保存。已有电脑备份、发现副本和分享链接需另行更新。').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(controller.routeById(fixture.route.id)!.title, title);
      expect(find.text(title), findsOneWidget);
      expect(find.text('保存名称'), findsNothing);
      expect(tester.takeException(), isNull);

      late JiyiRepository reopened;
      await tester.runAsync(() async {
        reopened = JiyiRepository(directory: fixture.directory);
        await reopened.initialize();
      });
      final persisted = reopened.hikes.singleWhere(
        (r) => r.id == fixture.route.id,
      );
      expect(persisted.title, title);
      expect(persisted.elapsedSeconds, fixture.route.elapsedSeconds);
      expect(persisted.endedAt, fixture.route.endedAt);
      expect(persisted.status, 'stopped');
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'computer logout cancellation keeps account; confirmed logout clears local routes',
    (tester) async {
      final fixture = await _open(tester);
      final controller = fixture.controller;
      final computer = _Computer();
      await tester.runAsync(
        () => controller.setComputer(computer, synchronize: false),
      );
      await tester.pumpWidget(
        MaterialApp(home: ComputerSettings(controller: controller)),
      );
      await tester.pumpAndSettle();
      final beforeRoutes = controller.hikes.map((r) => r.toJson()).toList();

      await tester.scrollUntilVisible(
        find.text('退出电脑账号'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('退出电脑账号'));
      await tester.pumpAndSettle();
      expect(find.text('退出电脑账号？'), findsOneWidget);
      expect(find.textContaining('清空本机记录'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(identical(controller.computer, computer), isTrue);
      expect(computer.logoutCalls, 0);
      expect(controller.hikes.map((r) => r.toJson()).toList(), beforeRoutes);

      await tester.tap(find.text('退出电脑账号'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('退出账号'));
      await _finishDiskAction(
        tester,
        () => controller.computer == null && !controller.loggingOut,
      );
      await tester.pumpAndSettle();
      expect(computer.logoutCalls, 1);
      expect(controller.computer, isNull);
      expect(controller.hikes.every((r) => r.isDemo), isTrue);
      expect(tester.takeException(), isNull);

      await tester.runAsync(() async {
        expect(
          await File(
            '${controller.repository.directoryPath}/settings.json',
          ).exists(),
          false,
        );
        final reopened = JiyiRepository(directory: fixture.directory);
        await reopened.initialize();
        expect(reopened.hikes.every((r) => r.isDemo), isTrue);
      });
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
