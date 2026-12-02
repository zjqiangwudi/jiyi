import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/screens/backup_manager.dart';
import 'package:jiyi_demo/screens/publication_manager.dart';
import 'package:jiyi_demo/services/computer_service.dart';

HikeRecord _route(String id, String title) => HikeRecord(
  id: id,
  title: title,
  startedAt: DateTime.utc(2026, 11, 5),
  endedAt: DateTime.utc(2026, 11, 5, 1),
);

class _Computer extends ComputerService {
  _Computer()
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-token',
        name: 'owner',
      );
  int restores = 0, visibilityChanges = 0, withdrawals = 0, closedLinks = 0;
  String visibility = 'private';
  bool published = true, sharing = true;
  List<String>? momentIds;
  @override
  Future<bool> matchesMomentsBackup(
    OwnedRecord record,
    List<CheckIn> stops,
  ) async => true;
  @override
  Future<bool> matchesBackup(
    String recordId,
    HikeRecord route,
    List<CheckIn> stops,
  ) async => true;
  @override
  Future<List<OwnedRecord>> ownedRecords() async => [
    OwnedRecord(
      id: 'server-own',
      localId: 'own-walk',
      title: '本机已有的徒步',
      photoCount: 0,
      videoCount: 0,
    ),
    OwnedRecord(
      id: 'server-new',
      localId: 'new-walk',
      title: '电脑新路线',
      photoCount: 0,
      videoCount: 0,
    ),
    if (momentIds != null)
      OwnedRecord(
        id: 'server-moments',
        localId: 'saved-moments',
        title: '电脑里的打卡',
        photoCount: 0,
        videoCount: 0,
        recordKind: 'moments',
        checkInIds: momentIds,
      ),
  ];
  @override
  Future<List<Map<String, dynamic>>> shares() async => sharing
      ? [
          {
            'id': 'share-one',
            'title': '发给朋友的路线',
            'expires':
                DateTime.now()
                    .add(const Duration(days: 1))
                    .millisecondsSinceEpoch /
                1000,
            'path': '/r/share-one',
            'url': 'http://127.0.0.1:8788/r/share-one',
          },
        ]
      : [];
  @override
  Future<RestoredRecord> previewRecord(String id, Directory cache) async =>
      RestoredRecord(_route('preview-only', '备份中的路线详情'), []);
  @override
  Future<RestoredRecord> restoreRecord(
    String id,
    Directory staging, {
    void Function(int, int)? onProgress,
  }) async {
    restores++;
    return RestoredRecord(
      _route(id == 'server-new' ? 'new-walk' : 'own-walk', '电脑新路线'),
      [],
    );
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
      return [
        {
          'localId': 'own-walk',
          'recordId': 'server-own',
          'visibility': visibility,
          'published': published,
          'discoveryId': published ? 'discovery-one' : null,
        },
      ];
    }
    if (path == '/discover') {
      return published
          ? [
              {'id': 'discovery-one', 'title': '圈内的路线故事', 'own': true},
            ]
          : [];
    }
    if (path == '/records/server-own/visibility') {
      visibilityChanges++;
      visibility = (json as Map)['visibility'] as String;
      return {'ok': true};
    }
    if (path == '/discover/discovery-one' && method == 'DELETE') {
      withdrawals++;
      published = false;
      return {'ok': true};
    }
    if (path == '/shares/share-one' && method == 'DELETE') {
      closedLinks++;
      sharing = false;
      return {'ok': true};
    }
    throw StateError('Unexpected request $path');
  }
}

Future<void> _driveDisk(WidgetTester tester, bool Function() finished) async {
  for (var i = 0; i < 150; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (finished()) return;
  }
  fail('Disk-backed action did not finish');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<({AppController controller, _Computer computer})> fixture(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Directory directory;
    late AppController controller;
    final computer = _Computer();
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('jiyi-management-ui-');
      final repo = JiyiRepository(directory: directory);
      await repo.initialize();
      await repo.saveHike(_route('own-walk', '本机自己的名称'));
      controller = AppController(repo);
      await controller.setComputer(computer, synchronize: false);
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      var flushed = false;
      Object? flushError;
      controller.repository.flush().then(
        (_) => flushed = true,
        onError: (Object error) {
          flushError = error;
          flushed = true;
        },
      );
      await _driveDisk(tester, () => flushed);
      if (flushError != null) throw flushError!;
      await tester.runAsync(() async {
        await directory.delete(recursive: true);
      });
    });
    return (controller: controller, computer: computer);
  }

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  testWidgets(
    '320px backup manager keeps an existing local route and restores a missing route',
    (tester) async {
      final f = await fixture(tester);
      var verified = false;
      void checkVerified() {
        verified =
            f.controller.backupLabel(f.controller.routeById('own-walk')!) ==
            '已备份';
      }

      f.controller.addListener(checkVerified);
      await tester.pumpWidget(
        MaterialApp(home: BackupManager(controller: f.controller)),
      );
      await _driveDisk(tester, () => verified);
      f.controller.removeListener(checkVerified);
      await tester.pumpAndSettle();
      await reveal(tester, find.text('选择要恢复的记录'));
      await tester.tap(find.text('选择要恢复的记录'));
      await tester.pumpAndSettle();
      expect(find.text('选择要恢复的备份'), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile).first)
            .value,
        false,
      );
      await tester.tap(find.byTooltip('查看备份详情').last);
      await tester.pumpAndSettle();
      expect(find.text('备份中的路线详情'), findsOneWidget);
      expect(find.text('发布到发现'), findsNothing);
      expect(f.computer.restores, 0);
      expect(f.controller.routeById('preview-only'), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('选择要恢复的备份'))).pop();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, '本机已有的徒步'), findsNothing);
      expect(f.computer.restores, 0);
      expect(f.controller.routeById('own-walk')!.title, '本机自己的名称');
      final missing = find.widgetWithText(ListTile, '电脑新路线');
      await reveal(tester, missing);
      await tester.tap(find.descendant(of: missing, matching: find.text('恢复')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复到手机'));
      await _driveDisk(
        tester,
        () =>
            !f.controller.transferring &&
            f.controller.routeById('new-walk') != null,
      );
      await tester.pumpAndSettle();
      expect(f.computer.restores, 1);
      expect(f.controller.routeById('own-walk')!.title, '本机自己的名称');
      expect(f.controller.routeById('new-walk')!.title, '电脑新路线');
      expect(find.widgetWithText(ListTile, '电脑新路线'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'standalone moments only become recoverable after the local moment is deleted',
    (tester) async {
      final f = await fixture(tester);
      f.computer.momentIds = ['saved-stop'];
      await tester.runAsync(
        () => f.controller.repository.saveCheckIn(
          CheckIn(
            id: 'saved-stop',
            title: '已备份的风',
            note: '',
            createdAt: DateTime(2026),
          ),
        ),
      );
      var verified = false;
      void changed() {
        verified =
            !f.controller.needsMomentsBackup &&
            f.controller.backupLabel(f.controller.routeById('own-walk')!) ==
                '已备份';
      }

      f.controller.addListener(changed);
      await tester.pumpWidget(
        MaterialApp(home: BackupManager(controller: f.controller)),
      );
      await _driveDisk(tester, () => verified);
      f.controller.removeListener(changed);
      await tester.pumpAndSettle();
      await reveal(tester, find.text('选择要恢复的记录'));
      expect(find.widgetWithText(ListTile, '电脑里的打卡'), findsNothing);
      await tester.runAsync(() => f.controller.removeCheckIn('saved-stop'));
      await tester.pumpAndSettle();
      await reveal(tester, find.widgetWithText(ListTile, '电脑里的打卡'));
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, '电脑里的打卡'),
          matching: find.text('恢复'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '320px publication manager confirms scope, withdrawal and link revocation independently',
    (tester) async {
      final f = await fixture(tester);
      await tester.pumpWidget(
        MaterialApp(home: PublicationManager(controller: f.controller)),
      );
      await tester.pumpAndSettle();
      final scope = find.widgetWithText(TextButton, '共享完整记录').first;
      await reveal(tester, scope);
      await tester.tap(scope);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(f.computer.visibilityChanges, 0);
      await tester.tap(scope);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(f.computer.visibilityChanges, 1);
      expect(f.computer.published, isTrue);
      expect(f.computer.sharing, isTrue);
      final withdraw = find.text('撤下');
      await reveal(tester, withdraw);
      await tester.tap(withdraw);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(f.computer.withdrawals, 0);
      await tester.tap(withdraw);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(f.computer.withdrawals, 1);
      expect(f.computer.visibility, 'circle');
      expect(f.computer.sharing, isTrue);
      final close = find.text('关闭链接');
      await reveal(tester, close);
      await tester.tap(close);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(f.computer.closedLinks, 0);
      await tester.tap(close);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(f.computer.closedLinks, 1);
      expect(f.computer.visibility, 'circle');
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
