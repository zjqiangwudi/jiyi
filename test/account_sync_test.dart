import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/main.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/services/discover_entry.dart';
import 'package:jiyi_demo/widgets/account_sync_banner.dart';
import 'package:jiyi_demo/widgets/comment_preview.dart';
import 'package:jiyi_demo/widgets/favorite_feedback.dart';
import 'package:jiyi_demo/screens/discovery_discussion.dart';
import 'package:jiyi_demo/screens/favorites_library.dart';

class _Cloud {
  final favorites = <String, Map<String, dynamic>>{};
  final records = <String, RestoredRecord>{};
}

HikeRecord _route(String id, [String title = '云端路线']) => HikeRecord(
  id: id,
  title: title,
  startedAt: DateTime(2026),
  elapsedSeconds: 600,
);

class _Computer extends ComputerService {
  _Computer(this.cloud)
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-token',
        name: 'owner',
      );
  final _Cloud cloud;
  bool offline = false;
  String? failedRecord;
  Completer<void>? metadataGate, putGate, photoGate;
  final enteredPut = Completer<void>();
  int restores = 0, puts = 0, deletes = 0;
  final List<String> requested = [];
  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    requested.add('$method $path');
    if (offline) throw const SocketException('offline');
    if (path == '/favorites') return cloud.favorites.values.toList();
    if (path.startsWith('/favorites/')) {
      final id = Uri.decodeComponent(path.split('/').last);
      if (method == 'PUT') {
        puts++;
        if (!enteredPut.isCompleted) enteredPut.complete();
        await putGate?.future;
        return cloud.favorites[id] = {
          ...Map<String, dynamic>.from(json as Map),
          'routeId': id,
          'available': true,
        };
      }
      deletes++;
      cloud.favorites.remove(id);
      return {'removed': true};
    }
    if (path.contains('/discussion')) {
      return {
        'revision': 1,
        'history': [],
        'nextBefore': null,
        'total': 4,
        'comments': [
          for (var i = 0; i < 4; i++)
            {
              'id': 'comment-$i',
              'author': '朋友 $i',
              'body': i == 0 ? '一路都有补给和树荫。' * 50 : '短评论 $i',
              'created': 2000000 + i,
              'canDelete': false,
              'replyTo': null,
            },
        ],
      };
    }
    if (path == '/records/status') return [];
    if (path == '/logout') return {'ok': true};
    throw StateError('Unexpected request $method $path');
  }

  @override
  Future<List<OwnedRecord>> ownedRecords() async {
    await metadataGate?.future;
    if (offline) throw const SocketException('offline');
    return [
      for (final e in cloud.records.entries)
        OwnedRecord(
          id: e.key,
          localId: e.value.route?.id ?? 'moments-bundle',
          title: e.value.route?.title ?? '独立瞬间',
          photoCount: 1,
          videoCount: 0,
          recordKind: e.value.recordKind,
          checkInIds: e.value.stops.map((s) => s.id).toList(),
        ),
    ];
  }

  @override
  Future<List<DiscoverEntry>> discoveries(Directory cache) async {
    if (offline) throw const SocketException('offline');
    return [];
  }

  @override
  Future<bool> matchesMomentsBackup(
    OwnedRecord record,
    List<CheckIn> stops,
  ) async => true;
  @override
  Future<RestoredRecord> restoreRecord(
    String id,
    Directory staging, {
    void Function(int, int)? onProgress,
  }) async {
    restores++;
    if (id == failedRecord) throw const SocketException('interrupted');
    onProgress?.call(1, 2);
    await photoGate?.future;
    await staging.create(recursive: true);
    final data = cloud.records[id]!;
    final photo = File('${staging.path}/original.jpg');
    await photo.writeAsBytes([1, 2, 3]);
    onProgress?.call(2, 2);
    return RestoredRecord(data.route, [
      for (final s in data.stops)
        CheckIn.fromJson({
          ...s.toJson(),
          'photoPath': photo.path,
          'photoPaths': [photo.path],
        }),
    ], recordKind: data.recordKind);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.jiyi/platform');
  setUp(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null),
  );
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<({Directory dir, AppController c})> open({
    WidgetTester? tester,
  }) async {
    final dir = await Directory.systemTemp.createTemp('jiyi-account-sync-');
    final c = AppController(JiyiRepository(directory: dir));
    await c.initialize();
    addTearDown(() async {
      if (tester != null) await tester.pumpWidget(const SizedBox());
      if (tester != null) {
        var done = false;
        Future.wait([
          c.repository.flush(),
          c.galleryPreferences.flush(),
          c.synchronizeFavorites(),
        ]).then((_) => done = true);
        for (var i = 0; i < 200 && !done; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(done, true);
        c.dispose();
        await tester.runAsync(() => dir.delete(recursive: true));
      } else {
        await c.synchronizeFavorites();
        c.dispose();
        await c.repository.flush();
        await dir.delete(recursive: true);
      }
    });
    return (dir: dir, c: c);
  }

  test(
    'successful login automatically restores missing route and standalone moments, preserves local edits and is idempotent',
    () async {
      final f = await open(), cloud = _Cloud();
      await f.c.repository.saveHike(_route('edited', '本机尚未备份的新名称'));
      cloud.records['old'] = RestoredRecord(_route('edited', '云端旧名称'), []);
      cloud.records['missing'] = RestoredRecord(_route('missing'), [
        CheckIn(
          id: 'remote-stop',
          title: '桥边',
          note: '风景',
          routeId: 'missing',
          createdAt: DateTime(2026),
        ),
      ]);
      cloud.records['moments'] = RestoredRecord(null, [
        CheckIn(
          id: 'standalone',
          title: '一个瞬间',
          note: '文字',
          createdAt: DateTime(2026),
        ),
      ], recordKind: 'moments');
      cloud.favorites['discovery-gone'] = {
        'routeId': 'discovery-gone',
        'title': '已经撤回的山路',
        'author': '朋友',
        'kind': 'discovery',
        'available': false,
        'reason': '作者已撤回或删除这条路线。',
      };
      final computer = _Computer(cloud);
      await f.c.setComputer(computer);
      await f.c.synchronizeAccount();
      expect(computer.restores, 2);
      expect(f.c.routeById('edited')!.title, '本机尚未备份的新名称');
      expect(f.c.routeById('missing'), isNotNull);
      expect(f.c.standaloneMoments.single.id, 'standalone');
      expect(f.c.repository.favorites, contains('discovery-gone'));
      expect(f.c.accountFavorites['discovery-gone']!.available, false);
      expect(f.c.accountSyncError, isNull);
      expect(f.c.accountSyncing, false);
      final localCount = f.c.checkIns.length;
      await f.c.synchronizeAccount();
      expect(computer.restores, 2);
      expect(f.c.checkIns.length, localCount);
      expect(
        jsonDecode(
          await File(
            '${f.c.repository.directoryPath}/settings.json',
          ).readAsString(),
        )['restorePending'],
        false,
      );
    },
  );

  test(
    'failed recovery keeps completed records and retries only the missing record',
    () async {
      final f = await open(), cloud = _Cloud();
      cloud.records['one'] = RestoredRecord(_route('one'), []);
      cloud.records['two'] = RestoredRecord(_route('two'), []);
      final computer = _Computer(cloud)..failedRecord = 'two';
      await f.c.setComputer(computer);
      await f.c.synchronizeAccount();
      expect(f.c.routeById('one'), isNotNull);
      expect(f.c.routeById('two'), isNull);
      expect(f.c.accountSyncError, contains('1 项备份'));
      expect(
        jsonDecode(
          await File(
            '${f.c.repository.directoryPath}/settings.json',
          ).readAsString(),
        )['restorePending'],
        true,
      );
      computer.failedRecord = null;
      await f.c.synchronizeAccount();
      expect(f.c.routeById('two'), isNotNull);
      expect(computer.restores, 3);
      expect(f.c.accountSyncError, isNull);
    },
  );

  test(
    'favorites survive logout and login on another device with the same account',
    () async {
      final a = await open(), b = await open(), cloud = _Cloud();
      a.c.computer = _Computer(cloud);
      await a.c.toggleFavorite('demo-hike-hangzhou');
      await a.c.synchronizeFavorites();
      expect(cloud.favorites, contains('demo-hike-hangzhou'));
      await a.c.logout();
      expect(a.c.repository.favorites, isEmpty);
      await b.c.setComputer(_Computer(cloud));
      await b.c.synchronizeAccount();
      expect(b.c.repository.favorites, contains('demo-hike-hangzhou'));
    },
  );

  test(
    'old device-only favorites merge into account favorites without replacing another devices collection',
    () async {
      final f = await open(), cloud = _Cloud();
      await f.c.repository.toggleFavorite('demo-hike-hangzhou');
      cloud.favorites['discovery-existing'] = {
        'routeId': 'discovery-existing',
        'title': '另一台手机收藏',
        'kind': 'discovery',
        'available': false,
        'reason': '已撤回',
      };
      await f.c.setComputer(_Computer(cloud));
      await f.c.synchronizeAccount();
      expect(
        f.c.repository.favorites,
        containsAll(['demo-hike-hangzhou', 'discovery-existing']),
      );
      expect(cloud.favorites, hasLength(2));
    },
  );

  test(
    'offline favorite changes persist and cancel wins over an older add request',
    () async {
      final f = await open(),
          cloud = _Cloud(),
          computer = _Computer(_Cloud())..offline = true;
      f.c.computer = computer;
      await f.c.toggleFavorite('discovery-wanted', title: '路上的风');
      await f.c.synchronizeFavorites();
      expect(f.c.pendingFavoritesCount, 1);
      expect(f.c.favoriteSyncError, isNotNull);
      expect(
        (f.c.repository.favoriteSync['pending']
            as Map)['discovery-wanted']['wanted'],
        true,
      );
      final online = _Computer(cloud)..putGate = Completer<void>();
      f.c.computer = online;
      final upload = f.c.synchronizeFavorites();
      await online.enteredPut.future;
      await f.c.toggleFavorite('discovery-wanted');
      online.putGate!.complete();
      await upload;
      expect(cloud.favorites, isEmpty);
      expect(f.c.repository.favorites, isNot(contains('discovery-wanted')));
      expect(f.c.pendingFavoritesCount, 0);
      expect(online.puts, 1);
      expect(online.deletes, 1);
    },
  );

  testWidgets(
    'slow login recovery has visible indeterminate and real transfer progress',
    (tester) async {
      late AppController c;
      late _Computer computer;
      await tester.runAsync(() async {
        c = (await open(tester: tester)).c;
        final cloud = _Cloud();
        cloud.records['one'] = RestoredRecord(_route('one'), []);
        computer = _Computer(cloud)
          ..metadataGate = Completer<void>()
          ..photoGate = Completer<void>();
        await c.setComputer(computer);
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: JiyiApp.theme,
          home: Scaffold(body: AccountSyncBanner(controller: c)),
        ),
      );
      await tester.pump();
      expect(find.textContaining('正在连接 NAS'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      computer.metadataGate!.complete();
      for (var i = 0; i < 200 && c.transferRouteId == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(find.textContaining('正在恢复 1/1'), findsOneWidget);
      expect(c.accountSyncProgress, .5);
      computer.photoGate!.complete();
      var done = false;
      c.synchronizeAccount().then((_) => done = true);
      for (var i = 0; i < 200 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(done, true);
      await tester.pump();
      expect(find.textContaining('同步完成'), findsOneWidget);
    },
  );

  testWidgets(
    'favorite feedback names the action and unavailable favorites remain visible by title',
    (tester) async {
      late AppController c;
      await tester.runAsync(() async {
        c = (await open(tester: tester)).c;
        c.computer = _Computer(_Cloud());
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    toggleFavoriteWithFeedback(ctx, c, 'demo-hike-hangzhou'),
                child: const Text('点收藏'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('点收藏'));
      for (
        var i = 0;
        i < 100 && find.textContaining('收藏成功').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(find.textContaining('收藏成功'), findsOneWidget);
      await tester.tap(find.text('点收藏'));
      for (
        var i = 0;
        i < 100 && find.textContaining('已取消收藏').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(find.textContaining('已取消收藏'), findsOneWidget);
      await tester.runAsync(() async {
        final computer = c.computer as _Computer;
        computer.cloud.favorites['discovery-gone'] = {
          'routeId': 'discovery-gone',
          'kind': 'discovery',
          'title': '记忆中的那条山路',
          'available': false,
          'reason': '作者已撤回或删除这条路线。',
        };
      });
      var synced = false;
      c.synchronizeFavorites().then((_) => synced = true);
      for (var i = 0; i < 200 && !synced; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(synced, true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: FavoritesSection(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('记忆中的那条山路'), findsOneWidget);
      expect(find.textContaining('作者已撤回'), findsOneWidget);
    },
  );

  testWidgets(
    'detail preview only shows three comments and long text opens full comment and reply page',
    (tester) async {
      late AppController c;
      await tester.runAsync(() async {
        c = (await open(tester: tester)).c;
        c.computer = _Computer(_Cloud());
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CommentPreview(
                controller: c,
                discoveryId: 'published-route',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('朋友 0'), findsOneWidget);
      expect(find.text('朋友 3'), findsNothing);
      expect(find.text('…查看更多'), findsOneWidget);
      final body = tester
          .widgetList<Text>(find.byType(Text))
          .firstWhere((v) => v.data?.startsWith('一路都有') == true);
      expect(body.maxLines, 2);
      expect(body.overflow, TextOverflow.ellipsis);
      await tester.tap(find.text('…查看更多'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DiscoveryDiscussion>(find.byType(DiscoveryDiscussion))
            .initialCommentId,
        'comment-0',
      );
      expect(find.text('路线讨论'), findsOneWidget);
      expect(find.byType(SelectableText), findsWidgets);
      expect(find.text('回复'), findsWidgets);
    },
  );
}
