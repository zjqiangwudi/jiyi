import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/services/formatting.dart';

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

  test('time format keeps seconds and full hours', () {
    expect(durationClock(59), '00:00:59');
    expect(durationClock(3601), '01:00:01');
    expect(durationClock(90061), '25:01:01');
  });

  test(
    'two entrances reuse token, keep unsynced data and remember address after logout',
    () async {
      final fixture = await _Fixture.create();
      try {
        await fixture.controller.changeServiceAddress(fixture.otherAddress);
        await fixture.controller.synchronizeAccount(restoreMissing: false);
        await fixture.controller.changeServiceAddress(fixture.address);
        await fixture.controller.synchronizeAccount(restoreMissing: false);
        expect(fixture.logins, 0);
        expect(fixture.controller.serviceEndpoints.length, 2);
        expect(fixture.controller.computer!.token, 'existing-session');
        expect(fixture.controller.routeById('unsynced'), isNotNull);
        expect(await fixture.photo.readAsBytes(), [1, 2, 3]);
        await fixture.controller.logout();
        expect(fixture.controller.routeById('unsynced'), isNull);
        expect(await fixture.photo.exists(), false);
        final saved = await File(
          '${fixture.controller.repository.directoryPath}/device-settings.json',
        ).readAsString();
        expect(saved, isNot(contains('existing-session')));
        expect(saved, isNot(contains('owner')));
        final reopened = AppController(
          JiyiRepository(directory: fixture.directory),
        );
        try {
          await reopened.initialize();
          expect(reopened.computer, isNull);
          expect(reopened.savedServiceAddress, fixture.address);
          expect(reopened.serviceEndpoints.length, 2);
        } finally {
          reopened.dispose();
        }
      } finally {
        await fixture.close();
      }
    },
  );

  test(
    'expired token is renewed for same account without losing local records',
    () async {
      final fixture = await _Fixture.create();
      try {
        fixture.expired = true;
        await expectLater(
          fixture.controller.changeServiceAddress(fixture.otherAddress),
          throwsA(
            isA<ServiceResponseException>().having(
              (e) => e.statusCode,
              'status',
              401,
            ),
          ),
        );
        expect(fixture.controller.computer!.baseUrl, fixture.address);
        await fixture.controller.renewServiceLogin(
          fixture.otherAddress,
          'fixture-password',
        );
        await fixture.controller.synchronizeAccount(restoreMissing: false);
        expect(fixture.controller.computer!.token, 'renewed-session');
        expect(fixture.controller.routeById('unsynced')!.title, '还没有同步');
        expect(await fixture.photo.exists(), true);
        expect(fixture.logins, 1);
      } finally {
        await fixture.close();
      }
    },
  );

  test(
    'different server or different account cannot adopt current journal',
    () async {
      final fixture = await _Fixture.create();
      try {
        fixture.remoteInstance = 'different-server';
        await expectLater(
          fixture.controller.changeServiceAddress(fixture.otherAddress),
          throwsStateError,
        );
        expect(fixture.sentTokenToOther, false);
        expect(fixture.controller.serviceEndpoints.length, 1);
        fixture.remoteInstance = 'same-server';
        fixture.remoteAccount = 'someone-else';
        await expectLater(
          fixture.controller.renewServiceLogin(
            fixture.otherAddress,
            'fixture-password',
          ),
          throwsStateError,
        );
        expect(fixture.controller.computer!.baseUrl, fixture.address);
        expect(fixture.controller.routeById('unsynced'), isNotNull);
        expect(await fixture.photo.exists(), true);
        expect(fixture.controller.changingService, false);
      } finally {
        await fixture.close();
      }
    },
  );
}

class _Fixture {
  _Fixture(this.directory, this.controller, this.servers, this.photo);
  final Directory directory;
  final AppController controller;
  final List<HttpServer> servers;
  final File photo;
  bool expired = false, sentTokenToOther = false;
  String remoteInstance = 'same-server', remoteAccount = 'same-owner';
  int logins = 0;
  String get address => 'http://127.0.0.1:${servers[0].port}';
  String get otherAddress => 'http://127.0.0.1:${servers[1].port}';
  static Future<_Fixture> create() async {
    final directory = await Directory.systemTemp.createTemp('jiyi-profiles-');
    final controller = AppController(JiyiRepository(directory: directory));
    await controller.initialize();
    final servers = [
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    ];
    final photo = File(
      '${controller.repository.directoryPath}/photos/keep.jpg',
    );
    await photo.writeAsBytes([1, 2, 3]);
    final fixture = _Fixture(directory, controller, servers, photo);
    for (final server in servers) {
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        final other = identical(server, servers[1]);
        if (other && request.headers.value('Authorization') != null) {
          fixture.sentTokenToOther = true;
        }
        dynamic result = <dynamic>[];
        switch (request.uri.path) {
          case '/api/v2/status':
            result = {
              'instanceId': other ? fixture.remoteInstance : 'same-server',
            };
          case '/api/v2/login':
            fixture.logins++;
            final data =
                jsonDecode(await utf8.decoder.bind(request).join()) as Map;
            expect(data['previousToken'], 'existing-session');
            result = {
              'token': 'renewed-session',
              'name': 'owner',
              'instanceId': fixture.remoteInstance,
              'accountId': fixture.remoteAccount,
              'previousSessionMatched': false,
            };
          case '/api/v2/records/owned':
            if (fixture.expired &&
                request.headers.value('Authorization') ==
                    'Bearer existing-session') {
              request.response.statusCode = 401;
              result = {'detail': 'session expired'};
            }
          case '/api/v2/logout':
            result = {'ok': true};
        }
        request.response.write(jsonEncode(result));
        await request.response.close();
      });
    }
    await controller.setComputer(
      ComputerService(
        baseUrl: fixture.address,
        token: 'existing-session',
        name: 'owner',
        instanceId: 'same-server',
        accountId: 'same-owner',
      ),
      synchronize: false,
    );
    await controller.repository.saveHike(
      HikeRecord(id: 'unsynced', title: '还没有同步', startedAt: DateTime(2026)),
    );
    await controller.repository.saveCheckIn(
      CheckIn(
        id: 'moment',
        title: '未同步照片',
        note: '',
        createdAt: DateTime(2026),
        photoPath: photo.path,
      ),
    );
    return fixture;
  }

  Future<void> close() async {
    await controller.synchronizeAccount(restoreMissing: false);
    await controller.computer?.close();
    controller.dispose();
    for (final server in servers) {
      await server.close(force: true);
    }
    await controller.repository.flush();
    await directory.delete(recursive: true);
  }
}
