import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/widgets/record_visibility.dart';

Map<String, dynamic> _row({
  String localId = 'local-walk',
  String visibility = 'private',
  bool published = true,
}) => {
  'localId': localId,
  'recordId': 'computer-$localId',
  'visibility': visibility,
  'published': published,
  'discoveryId': published ? 'discovery-$localId' : null,
};

class _StatusComputer extends ComputerService {
  _StatusComputer({this.response = const []})
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-token',
        name: 'owner',
      );

  dynamic response;
  Object? failure;
  Completer<dynamic>? pending;
  int calls = 0;

  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    expect(path, '/records/status');
    expect(method, 'GET');
    calls++;
    if (failure != null) throw failure!;
    if (pending != null) return pending!.future;
    return response;
  }
}

Widget _badge(AppController controller) => MaterialApp(
  home: Scaffold(
    body: RecordVisibilityBadge(controller: controller, routeId: 'local-walk'),
  ),
);

void main() {
  test(
    'status parsing keeps original access and publication independent',
    () async {
      final computer = _StatusComputer(
        response: [
          _row(),
          _row(localId: 'other-walk', visibility: 'circle', published: false),
        ],
      );
      final statuses = await computer.recordStatuses();
      expect(statuses[0].localId, 'local-walk');
      expect(statuses[0].recordId, 'computer-local-walk');
      expect(statuses[0].visibility, 'private');
      expect(statuses[0].published, isTrue);
      expect(statuses[0].discoveryId, 'discovery-local-walk');
      expect(statuses[1].visibility, 'circle');
      expect(statuses[1].published, isFalse);
      expect(statuses[1].discoveryId, isNull);
    },
  );

  test(
    'old computer response is an error rather than unpublished status',
    () async {
      final computer = _StatusComputer(response: {'detail': 'Not Found'});
      await expectLater(computer.recordStatuses(), throwsFormatException);
    },
  );

  testWidgets('disconnected and failed first sync never claim unpublished', (
    tester,
  ) async {
    final controller = AppController(JiyiRepository());
    addTearDown(controller.dispose);
    await tester.pumpWidget(_badge(controller));
    expect(find.text('本机保存'), findsOneWidget);
    expect(find.text('圈内状态 · 未连接'), findsOneWidget);
    expect(find.text('发现 · 未发布'), findsNothing);

    final computer = _StatusComputer()
      ..failure = const SocketException('offline');
    controller.computer = computer;
    controller.refresh();
    await tester.pump();
    expect(find.text('电脑状态 · 待同步'), findsOneWidget);
    await controller.loadRecordStatuses();
    await tester.pump();
    expect(controller.recordStatusError, isNotNull);
    expect(find.text('电脑状态 · 待同步'), findsOneWidget);
    expect(find.text('尚未备份'), findsNothing);
    expect(find.text('发现 · 未发布'), findsNothing);
    expect(find.text('完整备份 · 仅自己'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'badge explains private original and published copy; failure keeps last status',
    (tester) async {
      final computer = _StatusComputer(response: [_row()]);
      final controller = AppController(JiyiRepository())..computer = computer;
      addTearDown(controller.dispose);
      await controller.loadRecordStatuses();
      await tester.pumpWidget(_badge(controller));
      expect(find.text('完整备份 · 仅自己'), findsOneWidget);
      expect(find.text('发现 · 已发布 · 第 1 版'), findsOneWidget);

      await tester.tap(find.text('完整备份 · 仅自己'));
      await tester.pumpAndSettle();
      expect(find.text('谁可以看到这条记录'), findsOneWidget);
      expect(find.textContaining('已发布的副本仍可被圈内成员看到'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();

      computer.failure = const SocketException('offline');
      await controller.loadRecordStatuses();
      await tester.pump();
      expect(find.text('完整备份 · 仅自己'), findsOneWidget);
      expect(find.text('发现 · 已发布 · 第 1 版'), findsOneWidget);
      expect(find.text('上次同步'), findsOneWidget);
      // A successful empty response is authoritative and clears the old cache.
      computer.failure = null;
      computer.response = [];
      await controller.loadRecordStatuses();
      await tester.pump();
      expect(find.text('尚未备份'), findsOneWidget);
      expect(find.text('上次同步'), findsNothing);
      expect(find.text('发现 · 已发布 · 第 1 版'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'late response from previous account cannot replace current account status',
    () async {
      final oldComputer = _StatusComputer()..pending = Completer<dynamic>();
      final controller = AppController(JiyiRepository())
        ..computer = oldComputer;
      addTearDown(controller.dispose);
      final oldLoad = controller.loadRecordStatuses();
      final current = _StatusComputer(
        response: [_row(localId: 'current-account', published: false)],
      );
      controller.computer = current;
      await controller.loadRecordStatuses();
      oldComputer.pending!.complete([_row(localId: 'previous-account')]);
      await oldLoad;
      expect(controller.recordStatuses.keys, ['current-account']);
      expect(controller.recordStatusesLoaded, isTrue);
      expect(controller.loadingRecordStatuses, isFalse);
      expect(controller.recordStatusError, isNull);
    },
  );
}
