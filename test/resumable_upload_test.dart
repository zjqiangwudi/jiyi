import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/services/computer_service.dart';

class _UploadFixture {
  late final HttpServer server;
  final accepted = BytesBuilder(copy: false);
  final paths = <String>[];
  final offsets = <int>[];
  int inits = 0;
  int completes = 0;
  int legacyCalls = 0;
  int? failAt;
  bool failed = false;
  bool done = false;
  bool invalidInit = false;
  bool invalidProgress = false;
  bool invalidOffset = false;
  bool rejectAuth = false;
  bool redirectInit = false;
  String? hash;
  int? size;
  final id = 'upload_session_1234567890';
  final mediaId = 'media_original_123456789';

  Future<ComputerService> open() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      paths.add(request.uri.path);
      expect(request.headers.value('Authorization'), 'Bearer owner-session');
      request.response.headers.contentType = ContentType.json;
      if (rejectAuth) {
        await request.drain<void>();
        request.response.statusCode = 401;
        request.response.write(jsonEncode({'detail': '请重新登录'}));
      } else if (request.uri.path == '/api/v2/media') {
        legacyCalls++;
        final bytes = await request.fold<List<int>>(
          [],
          (all, part) => all..addAll(part),
        );
        expect(bytes, [1, 2, 3]);
        request.response.write(jsonEncode({'id': 'legacy-photo'}));
      } else if (request.uri.path == '/api/v2/media/uploads') {
        inits++;
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        expect(data['kind'], 'photo');
        hash ??= data['sha256'] as String;
        size ??= data['size'] as int;
        expect(data['sha256'], hash);
        expect(data['size'], size);
        if (redirectInit) {
          request.response.statusCode = 302;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            '/should-not-follow',
          );
          request.response.write(jsonEncode({'detail': '不应跟随跳转'}));
          await request.response.close();
          return;
        }
        request.response.write(
          jsonEncode({
            'id': invalidInit ? '../bad' : id,
            'offset': invalidOffset ? -1 : accepted.length,
            'chunkSize': 2 * 1024 * 1024,
            if (done) 'mediaId': mediaId,
          }),
        );
      } else if (request.uri.path.endsWith('/complete')) {
        await request.drain<void>();
        completes++;
        expect(accepted.length, size);
        expect(sha256.convert(accepted.toBytes()).toString(), hash);
        done = true;
        request.response.write(jsonEncode({'id': mediaId}));
      } else {
        expect(request.method, 'PUT');
        final offset = int.parse(request.uri.queryParameters['offset']!);
        offsets.add(offset);
        expect(offset, accepted.length);
        final bytes = await request.fold<List<int>>(
          [],
          (all, part) => all..addAll(part),
        );
        expect(bytes.length, lessThanOrEqualTo(2 * 1024 * 1024));
        if (failAt != null && accepted.length >= failAt! && !failed) {
          failed = true;
          request.response.statusCode = 503;
          request.response.write(jsonEncode({'detail': '临时断开'}));
        } else {
          accepted.add(bytes);
          request.response.write(
            jsonEncode({'offset': invalidProgress ? offset : accepted.length}),
          );
        }
      }
      await request.response.close();
    });
    return ComputerService(
      baseUrl: 'http://127.0.0.1:${server.port}',
      token: 'owner-session',
      name: 'owner',
    );
  }

  Future<void> close() => server.close(force: true);
}

void main() {
  test(
    'large photo resumes at accepted server offset after interrupted upload',
    () async {
      final fixture = _UploadFixture()..failAt = 4 * 1024 * 1024;
      final client = await fixture.open();
      addTearDown(fixture.close);
      final photo = Uint8List(9 * 1024 * 1024 + 137);
      for (var i = 0; i < photo.length; i++) {
        photo[i] = i % 251;
      }
      await expectLater(
        client.uploadPhoto(photo),
        throwsA(isA<HttpException>()),
      );
      expect(fixture.accepted.length, 4 * 1024 * 1024);
      expect(fixture.completes, 0);
      final beforeRetry = fixture.offsets.length;
      expect(await client.uploadPhoto(photo), fixture.mediaId);
      expect(fixture.offsets[beforeRetry], 4 * 1024 * 1024);
      expect(fixture.accepted.toBytes(), photo);
      expect(fixture.inits, 2);
      expect(fixture.completes, 1);
      final completedRequests = fixture.offsets.length;
      expect(await client.uploadPhoto(photo), fixture.mediaId);
      expect(fixture.offsets.length, completedRequests);
      expect(fixture.completes, 1);
    },
  );

  test(
    'small photo keeps original request path and authentication errors stop upload',
    () async {
      final fixture = _UploadFixture();
      final client = await fixture.open();
      addTearDown(fixture.close);
      expect(await client.uploadPhoto([1, 2, 3]), 'legacy-photo');
      expect(fixture.legacyCalls, 1);
      expect(fixture.inits, 0);
      fixture.rejectAuth = true;
      await expectLater(
        client.uploadPhoto(Uint8List(9 * 1024 * 1024)),
        throwsA(isA<HttpException>()),
      );
      expect(fixture.offsets, isEmpty);
      expect(fixture.completes, 0);
      fixture.rejectAuth = false;
      fixture.redirectInit = true;
      await expectLater(
        client.uploadPhoto(Uint8List(9 * 1024 * 1024)),
        throwsA(isA<HttpException>()),
      );
      expect(fixture.paths, isNot(contains('/should-not-follow')));
    },
  );

  test(
    'invalid upload session and nonadvancing offset fail without retry loops',
    () async {
      final fixture = _UploadFixture()..invalidInit = true;
      final client = await fixture.open();
      addTearDown(fixture.close);
      final photo = Uint8List(9 * 1024 * 1024);
      await expectLater(client.uploadPhoto(photo), throwsFormatException);
      expect(fixture.offsets, isEmpty);
      fixture.invalidInit = false;
      fixture.invalidOffset = true;
      await expectLater(client.uploadPhoto(photo), throwsFormatException);
      expect(fixture.offsets, isEmpty);
      fixture.invalidOffset = false;
      fixture.invalidProgress = true;
      await expectLater(client.uploadPhoto(photo), throwsFormatException);
      expect(fixture.offsets, hasLength(1));
      expect(fixture.completes, 0);
    },
  );
}
