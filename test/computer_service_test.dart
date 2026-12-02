import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/services/computer_service.dart';

void main() {
  test('computer address restricts plain HTTP to a local network', () {
    expect(
      ComputerService.validateAddress(' http://192.168.1.8:8788/ '),
      'http://192.168.1.8:8788',
    );
    expect(
      ComputerService.validateAddress('https://example.com'),
      'https://example.com',
    );
    for (final value in [
      'http://example.com',
      'http://172.32.0.1',
      'http://user:pass@192.168.1.8',
      'https://example.com/path',
      'https://example.com?token=secret',
    ]) {
      expect(
        () => ComputerService.validateAddress(value),
        throwsFormatException,
      );
    }
  });

  test(
    'sign in then back up privately without exposing phone file paths',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final directory = await Directory.systemTemp.createTemp('jiyi-computer-');
      addTearDown(() async {
        await server.close(force: true);
        await directory.delete(recursive: true);
      });
      final file = File('${directory.path}/private-photo.jpg');
      await file.writeAsBytes([1, 2, 3]);
      final requests = <String>[];
      Map<String, dynamic>? stored;
      final listener = server.listen((request) async {
        requests.add(request.uri.path);
        if (request.uri.path == '/api/v2/login') {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          expect(body['password'], 'test-password');
          request.response.write(
            jsonEncode({'token': 'test-session', 'name': 'owner'}),
          );
        } else {
          expect(request.headers.value('Authorization'), 'Bearer test-session');
          if (request.uri.path == '/api/v2/media') {
            final bytes = await request.fold<List<int>>(
              [],
              (all, part) => all..addAll(part),
            );
            expect(bytes, [1, 2, 3]);
            request.response.write(jsonEncode({'id': 'computer-photo'}));
          } else {
            stored = Map<String, dynamic>.from(
              jsonDecode(await utf8.decoder.bind(request).join()) as Map,
            );
            request.response.write(
              jsonEncode({'id': 'computer-record', 'private': true}),
            );
          }
        }
        await request.response.close();
      });
      addTearDown(listener.cancel);
      final connection = await ComputerService.signIn(
        address: 'http://127.0.0.1:${server.port}',
        name: 'owner',
        password: 'test-password',
      );
      final route = HikeRecord(
        id: 'walk1',
        title: '散步',
        startedAt: DateTime.utc(2026, 11, 4),
        points: const [],
      );
      final result = await connection.backup(route, [
        CheckIn(
          id: 'check1',
          title: '今天的风',
          note: '沿途',
          photoPath: file.path,
          createdAt: DateTime.utc(2026, 11, 4),
          routeId: 'walk1',
        ),
      ]);
      expect(result, 'computer-record');
      expect(requests, ['/api/v2/login', '/api/v2/media', '/api/v2/records']);
      expect(stored!['checkIns'][0]['photoId'], 'computer-photo');
      expect(stored!['checkIns'][0].containsKey('photoPath'), isFalse);
      expect(jsonEncode(stored), isNot(contains('test-session')));
    },
  );
}
