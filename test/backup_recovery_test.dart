import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/computer_service.dart';

HikeRecord _route({String title = '本机版本', String status = 'stopped'}) =>
    HikeRecord(
      id: 'own-walk',
      title: title,
      startedAt: DateTime.utc(2026, 11, 5),
      status: status,
      endedAt: status == 'stopped' ? DateTime.utc(2026, 11, 5, 1) : null,
    );
CheckIn _stop(
  String id, {
  String? routeId = 'own-walk',
  String note = '本机文字',
  List<String> paths = const [],
}) => CheckIn(
  id: id,
  title: '沿途',
  note: note,
  routeId: routeId,
  createdAt: DateTime.utc(2026, 11, 5),
  photoPath: paths.firstOrNull,
  photoPaths: paths,
);

class _Computer extends ComputerService {
  _Computer({super.name = 'owner', this.fail = false})
    : super(baseUrl: 'http://127.0.0.1:8788', token: 'test-token');
  bool fail;
  int backups = 0;
  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    if (path == '/records/status') return [];
    throw StateError('Unexpected request $path');
  }

  @override
  Future<String> backup(HikeRecord route, List<CheckIn> stops) async {
    backups++;
    if (fail) throw const SocketException('服务暂不可达');
    return 'server-record';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // These are integration tests against an isolated loopback server, never a
  // real NAS. Flutter's default image-test HTTP stub would otherwise return400.
  HttpOverrides.global = null;
  Future<JiyiRepository> repository() async {
    final directory = await Directory.systemTemp.createTemp(
      'jiyi-backup-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final repo = JiyiRepository(directory: directory);
    await repo.initialize();
    return repo;
  }

  test(
    'restore keeps local by default and atomically remaps colliding check-ins',
    () async {
      final repo = await repository();
      await repo.saveHike(_route());
      await repo.saveCheckIn(_stop('local-stop'));
      await repo.saveCheckIn(
        _stop('collision', routeId: null, note: '独立内容必须保留'),
      );
      final incoming = HikeRecord.fromJson({
        ..._route(title: '备份版本').toJson(),
        'coverCheckInId': 'collision',
        'storyOrder': ['collision'],
      });
      expect(
        await repo.restoreHike(incoming, [_stop('collision', note: '备份照片')]),
        isFalse,
      );
      expect(repo.hikes.singleWhere((r) => r.id == 'own-walk').title, '本机版本');
      expect(repo.checkIns.any((s) => s.id == 'local-stop'), isTrue);
      expect(
        await repo.restoreHike(incoming, [
          _stop('collision', note: '备份照片'),
        ], replaceExisting: true),
        isTrue,
      );
      expect(
        repo.checkIns.singleWhere((s) => s.id == 'collision').note,
        '独立内容必须保留',
      );
      final restored = repo.checkIns.singleWhere(
        (s) => s.routeId == 'own-walk',
      );
      expect(restored.id, isNot('collision'));
      final ready = repo.hikes.singleWhere((r) => r.id == 'own-walk');
      expect(ready.coverCheckInId, restored.id);
      expect(ready.storyOrder, [restored.id]);
      final reopened = JiyiRepository(
        directory: Directory(repo.directoryPath!).parent,
      );
      await reopened.initialize();
      expect(
        reopened.hikes.singleWhere((r) => r.id == 'own-walk').title,
        '备份版本',
      );
      expect(
        reopened.checkIns.singleWhere((s) => s.id == 'collision').note,
        '独立内容必须保留',
      );
    },
  );

  test('restore cannot overwrite an active recording', () async {
    final repo = await repository();
    await repo.saveHike(_route(status: 'recording'));
    await expectLater(
      repo.restoreHike(_route(title: '旧备份'), [], replaceExisting: true),
      throwsStateError,
    );
    expect(repo.hikes.singleWhere((r) => r.id == 'own-walk').isActive, isTrue);
    expect(repo.hikes.singleWhere((r) => r.id == 'own-walk').title, '本机版本');
  });

  test(
    'standalone restoration creates no fake hike and preserves collisions',
    () async {
      final repo = await repository();
      final count = repo.hikes.length;
      await repo.saveCheckIn(_stop('same', routeId: null));
      await repo.saveCheckIn(_stop('hike-stop', note: '已有徒步打卡'));
      expect(
        await repo.restoreMoments([_stop('same', routeId: null, note: '旧版本')]),
        isFalse,
      );
      expect(repo.checkIns.singleWhere((s) => s.id == 'same').note, '本机文字');
      expect(
        await repo.restoreMoments([
          _stop('same', routeId: null, note: '替换版本'),
          _stop('hike-stop', routeId: null, note: '恢复的独立打卡'),
        ], replaceExisting: true),
        isTrue,
      );
      expect(repo.hikes.length, count);
      expect(
        repo.checkIns.singleWhere((s) => s.id == 'hike-stop').routeId,
        'own-walk',
      );
      expect(
        repo.checkIns.where((s) => s.note == '恢复的独立打卡').single.routeId,
        isNull,
      );
    },
  );

  test(
    'backups are opt-in and failed queue survives reopen without crossing accounts',
    () async {
      final repo = await repository();
      await repo.saveHike(_route());
      final c = AppController(repo);
      addTearDown(c.dispose);
      final computer = _Computer(fail: true);
      await c.setComputer(computer, synchronize: false);
      expect(c.autoBackup, isFalse);
      await c.recordEdited('own-walk');
      expect(computer.backups, 0);
      expect(c.backupEntries, isEmpty);
      await expectLater(
        c.backupRoute('own-walk'),
        throwsA(isA<SocketException>()),
      );
      expect(c.backupEntries['own-walk']!.status, 'failed');
      expect(c.backupLabel(_route()), contains('失败'));
      final queued =
          jsonDecode(
                await File(
                  '${repo.directoryPath}/backup-state.json',
                ).readAsString(),
              )
              as Map;
      expect(jsonEncode(queued), contains('failed'));
      final reopened = JiyiRepository(
        directory: Directory(repo.directoryPath!).parent,
      );
      await reopened.initialize();
      final c2 = AppController(reopened);
      addTearDown(c2.dispose);
      final other = _Computer(name: 'other');
      await c2.setComputer(other, synchronize: false);
      await c2.retryBackups();
      expect(other.backups, 0);
      expect(c2.backupEntries, isEmpty);
      final same = _Computer();
      await c2.setComputer(same, synchronize: false);
      expect(c2.backupEntries['own-walk']!.status, 'failed');
      await c2.retryBackups();
      expect(same.backups, 1);
      expect(c2.backupLabel(_route()), '已备份');
      expect(c2.pendingBackupCount, 0);
    },
  );

  test('simultaneous backup taps upload only once', () async {
    final repo = await repository();
    await repo.saveHike(_route());
    final c = AppController(repo);
    addTearDown(c.dispose);
    final computer = _Computer();
    await c.setComputer(computer, synchronize: false);
    await Future.wait([c.backupRoute('own-walk'), c.backupRoute('own-walk')]);
    expect(computer.backups, 1);
    expect(c.backupEntries['own-walk']!.status, 'saved');
  });

  test(
    'multi-photo private upload strips all phone paths and keeps standalone kind',
    () async {
      final repo = await repository();
      final a = File('${repo.directoryPath}/a.jpg'),
          b = File('${repo.directoryPath}/b.jpg');
      await a.writeAsBytes([1, 2]);
      await b.writeAsBytes([3, 4]);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var photos = 0;
      Map? record, moments;
      final subscription = server.listen((r) async {
        expect(r.headers.value('Authorization'), 'Bearer test-token');
        final bytes = await r.fold<List<int>>(
          [],
          (all, part) => all..addAll(part),
        );
        if (r.uri.path.endsWith('/media')) {
          photos++;
          r.response.write(
            jsonEncode({
              'id': 'photo-identifier-${photos.toString().padLeft(4, '0')}',
            }),
          );
        } else {
          final value = jsonDecode(utf8.decode(bytes)) as Map;
          if (r.uri.path.endsWith('/moments')) {
            moments = value;
          } else {
            record = value;
          }
          r.response.write(jsonEncode({'id': 'server-record'}));
        }
        await r.response.close();
      });
      addTearDown(subscription.cancel);
      final service = ComputerService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        token: 'test-token',
        name: 'owner',
      );
      await service.backup(_route(), [
        _stop('two', paths: [a.path, b.path]),
      ]);
      expect(record!['checkIns'][0]['photoIds'], hasLength(2));
      expect(
        record!['checkIns'][0]['photoId'],
        record!['checkIns'][0]['photoIds'][0],
      );
      expect(record!['checkIns'][0].containsKey('photoPath'), isFalse);
      expect(record!['checkIns'][0].containsKey('photoPaths'), isFalse);
      await service.backupMoments('moments-device', [
        _stop('independent', routeId: null, paths: [a.path, b.path]),
      ]);
      expect(moments!['recordKind'], 'moments');
      expect(moments!.containsKey('route'), isFalse);
      expect(moments!['checkIns'][0]['routeId'], isNull);
      expect(moments!['checkIns'][0]['photoIds'], hasLength(2));
      expect(photos, 4);
    },
  );

  test(
    'restore downloads every owner photo and ignores server-local file paths',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'jiyi-restore-http-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      const ids = ['photo-identifier-one', 'photo-identifier-two'];
      final subscription = server.listen((r) async {
        requests.add(r.uri.path);
        expect(r.headers.value('Authorization'), 'Bearer test-token');
        if (r.uri.path.endsWith('/restore')) {
          r.response.write(
            jsonEncode({
              'payload': {
                'id': 'own-walk',
                'title': '恢复的轨迹',
                'recordKind': 'route',
                'route': _route(status: 'recording').toJson(),
                'checkIns': [
                  {
                    ..._stop('stop').toJson(),
                    'photoPath': '/outside/private.jpg',
                    'photoPaths': ['/outside/other.jpg'],
                    'photoId': ids[0],
                    'photoIds': ids,
                  },
                ],
              },
            }),
          );
        } else {
          r.response.headers.contentType = ContentType('image', 'png');
          r.response.add([137, 80, 78, 71]);
        }
        await r.response.close();
      });
      addTearDown(subscription.cancel);
      final service = ComputerService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        token: 'test-token',
        name: 'owner',
      );
      final restored = await service.restoreRecord('server-record', directory);
      expect(restored.route!.isActive, isFalse);
      expect(restored.route!.title, '恢复的轨迹');
      expect(restored.stops.single.allPhotoPaths, hasLength(2));
      for (final path in restored.stops.single.allPhotoPaths) {
        expect(path, startsWith(directory.path));
        expect(await File(path).exists(), isTrue);
      }
      expect(requests.where((p) => p.endsWith('/original')), hasLength(2));
    },
  );
}
