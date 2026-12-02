import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/computer_service.dart';

class _Old extends ComputerService {
  Completer<void>? hold;
  @override
  Future<void> close() async {
    if (hold?.isCompleted == false) hold!.complete();
    await super.close();
  }

  _Old()
    : super(
        baseUrl: 'http://127.0.0.1:9',
        token: 'test-session',
        name: 'owner',
      );
  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    await hold?.future;
    throw const SocketException('old tunnel stopped');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  setUp(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('app.jiyi/platform'),
          (_) async => null,
        ),
  );
  for (final accepted in [true, false]) {
    test(
      'address replacement ${accepted ? 'preserves local data and account scopes' : 'rejects unverified service and keeps original connection'}',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'jiyi-change-address-',
        );
        final c = AppController(JiyiRepository(directory: directory));
        await c.initialize();
        final old = _Old();
        c.computer = old;
        await c.repository.saveHike(
          HikeRecord(
            id: 'local-walk',
            title: '未备份的本机路线',
            startedAt: DateTime(2026),
          ),
        );
        final photo = File('${c.repository.directoryPath}/photos/keep.jpg');
        await photo.writeAsBytes([1, 2, 3]);
        await c.repository.saveCheckIn(
          CheckIn(
            id: 'moment',
            title: '本机照片',
            note: '未备份',
            createdAt: DateTime(2026),
            photoPath: photo.path,
          ),
        );
        if (accepted) old.hold = Completer<void>();
        await c.toggleFavorite('demo-hike-hangzhou');
        if (!accepted) await c.synchronizeFavorites();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
            cloud = <String, Map<String, dynamic>>{};
        final subscription = server.listen((r) async {
          expect(r.headers.value('authorization'), 'Bearer test-session');
          r.response.headers.contentType = ContentType.json;
          if (!accepted) {
            r.response.statusCode = 401;
            r.response.write('{"detail":"invalid session"}');
          } else if (r.uri.path.startsWith('/api/v2/favorites/')) {
            final id = r.uri.pathSegments.last;
            cloud[id] = Map<String, dynamic>.from(
              jsonDecode(await utf8.decoder.bind(r).join()) as Map,
            );
            r.response.write(jsonEncode(cloud[id]));
          } else if (r.uri.path == '/api/v2/favorites') {
            r.response.write(jsonEncode(cloud.values.toList()));
          } else {
            r.response.write('[]');
          }
          await r.response.close();
        });
        try {
          final address = 'http://127.0.0.1:${server.port}';
          if (accepted) {
            await c.changeServiceAddress(address);
            await c.synchronizeAccount(restoreMissing: false);
            expect(c.computer!.baseUrl, address);
            expect(c.computer!.token, old.token);
            expect(c.repository.favoriteSync['scope'], '$address\nowner');
            expect(c.repository.favorites, contains('demo-hike-hangzhou'));
            expect(c.pendingFavoritesCount, 0);
          } else {
            await expectLater(
              c.changeServiceAddress(address),
              throwsA(
                isA<ServiceResponseException>().having(
                  (e) => e.statusCode,
                  'status',
                  401,
                ),
              ),
            );
            expect(identical(c.computer, old), true);
            expect(c.repository.favoriteSync['scope'], '${old.baseUrl}\nowner');
          }
          expect(c.routeById('local-walk')!.title, '未备份的本机路线');
          expect(c.checkIns.singleWhere((s) => s.id == 'moment').note, '未备份');
          expect(await photo.readAsBytes(), [1, 2, 3]);
        } finally {
          await c.synchronizeFavorites();
          c.dispose();
          await subscription.cancel();
          await server.close(force: true);
          await c.repository.flush();
          await directory.delete(recursive: true);
        }
      },
    );
  }

}
