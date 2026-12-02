import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart';

import '../models.dart';
import 'share_service.dart';
import 'discover_entry.dart';
import 'record_status.dart';
import 'backup_entry.dart';

class OwnedRecord {
  const OwnedRecord({
    required this.id,
    required this.localId,
    required this.title,
    required this.photoCount,
    required this.videoCount,
    this.updated,
    this.recordKind = 'route',
    this.checkInIds,
  });
  final String id, localId, title;
  final int photoCount, videoCount;
  final DateTime? updated;
  final String recordKind;
  final List<String>? checkInIds;
  factory OwnedRecord.fromJson(Map<String, dynamic> json) => OwnedRecord(
    id: json['id'] as String,
    localId: json['localId'] as String,
    title: json['title'] as String? ?? '我的徒步',
    photoCount: (json['photoCount'] as num?)?.toInt() ?? 0,
    videoCount: (json['videoCount'] as num?)?.toInt() ?? 0,
    recordKind: json['recordKind'] == 'moments' ? 'moments' : 'route',
    checkInIds: (json['checkInIds'] as List?)?.whereType<String>().toList(),
    updated: json['updated'] is num
        ? DateTime.fromMillisecondsSinceEpoch(
            ((json['updated'] as num) * 1000).round(),
          )
        : DateTime.tryParse('${json['updated']}'),
  );
}

class RestoredRecord {
  const RestoredRecord(this.route, this.stops, {this.recordKind = 'route'});
  final HikeRecord? route;
  final List<CheckIn> stops;
  final String recordKind;
}

/// Credentials are saved only in the app's private settings, never in a share.
class ComputerService {
  ComputerService({
    required this.baseUrl,
    required this.token,
    required this.name,
    this.instanceId = '',
    this.accountId = '',
    this.previousSessionMatched = false,
    this.serviceAddresses = const [],
  });
  final String baseUrl;
  final String token;
  final String name;
  String instanceId, accountId;
  final List<String> serviceAddresses;
  final bool previousSessionMatched;
  bool _closed = false;
  final Set<HttpClient> _clients = {};
  final Set<Future<dynamic>> _jobs = {};
  Future<T> _run<T>(Future<T> Function() work) async {
    if (_closed) throw StateError('账号已退出。');
    final task = work();
    _jobs.add(task);
    try {
      return await task;
    } finally {
      _jobs.remove(task);
    }
  }

  Future<void> close() async {
    _closed = true;
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
    await Future.wait(
      _jobs.toList().map((f) async {
        try {
          await f;
        } on Object {
          /* Cancelled. */
        }
      }),
    );
  }

  void Function(int completed, int total)? backupProgress;
  Future<bool> matchesBackup(
    String recordId,
    HikeRecord route,
    List<CheckIn> stops,
  ) => _matchesContent(recordId, route.id, route.title, stops, route: route);
  Future<bool> matchesMomentsBackup(OwnedRecord record, List<CheckIn> stops) =>
      _matchesContent(record.id, record.localId, record.title, stops);
  Future<bool> _matchesContent(
    String recordId,
    String localId,
    String title,
    List<CheckIn> stops, {
    HikeRecord? route,
  }) async {
    final hashes = <String, List<String>>{}, items = <Map<String, dynamic>>[];
    for (final stop in stops) {
      final selected = <String>[];
      for (final path in stop.allPhotoPaths) {
        if (path.startsWith('assets/')) {
          selected.add(
            sha256
                .convert((await rootBundle.load(path)).buffer.asUint8List())
                .toString(),
          );
        } else {
          final file = File(path);
          if (!await file.exists()) return false;
          selected.add((await sha256.bind(file.openRead()).first).toString());
        }
      }
      hashes[stop.id] = selected.toSet().toList();
      items.add(
        stop.toJson()
          ..remove('photoPath')
          ..remove('photoPaths'),
      );
    }
    final result = await request(
      '/records/${Uri.encodeComponent(recordId)}/matches',
      method: 'POST',
      json: {
        'id': localId,
        'title': title,
        'recordKind': route == null ? 'moments' : 'route',
        'route': route?.toJson() ?? {},
        'checkIns': items,
        'photoHashes': hashes,
      },
    );
    return result['matches'] == true;
  }

  factory ComputerService.fromJson(Map<String, dynamic> value) =>
      ComputerService(
        baseUrl: value['baseUrl'] as String,
        token: value['token'] as String,
        name: value['name'] as String,
        instanceId: value['instanceId'] as String? ?? '',
        accountId: value['accountId'] as String? ?? '',
        serviceAddresses: (value['serviceAddresses'] as List? ?? [])
            .whereType<String>()
            .take(4)
            .toList(),
      );
  Map<String, dynamic> toJson() => {
    'baseUrl': baseUrl,
    'token': token,
    'name': name,
    'instanceId': instanceId,
    'accountId': accountId,
    'serviceAddresses': serviceAddresses,
  };

  static String validateAddress(String input) {
    final value = input.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.path.isNotEmpty) {
      throw const FormatException('请输入电脑地址，例如 http://192.168.1.8:8788。');
    }
    final host = uri.host.toLowerCase();
    final parts = host.split('.').map(int.tryParse).toList();
    final private =
        host == 'localhost' ||
        host == '::1' ||
        (parts.length == 4 &&
            parts.every((p) => p != null && p >= 0 && p <= 255) &&
            (parts[0] == 10 ||
                parts[0] == 127 ||
                (parts[0] == 192 && parts[1] == 168) ||
                (parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31)));
    if (uri.scheme == 'http' && !private) {
      throw const FormatException('外网连接请使用 HTTPS；HTTP 仅用于同一 Wi-Fi 测试。');
    }
    return value;
  }

  static Future<ComputerService> signIn({
    required String address,
    required String name,
    required String password,
    String? invite,
    String? previousToken,
  }) async {
    final match = invite == null
        ? null
        : RegExp(r'JY-[A-F0-9]{8}-[A-Za-z0-9_-]{16}').firstMatch(invite);
    final cleanInvite =
        match?.group(0) ??
        invite?.replaceAll(RegExp(r'[\s\u200B-\u200D\uFEFF]'), '');
    final base = validateAddress(address);
    final pending = ComputerService(
      baseUrl: base,
      token: '',
      name: name.trim(),
    );
    final result = await pending.request(
      invite == null ? '/login' : '/register',
      method: 'POST',
      json: {
        'name': name.trim(),
        'password': password,
        if (invite != null) 'invite': cleanInvite,
        'previousToken': ?previousToken,
      },
    );
    return ComputerService(
      baseUrl: base,
      token: result['token'] as String,
      name: result['name'] as String,
      instanceId: result['instanceId'] as String? ?? '',
      accountId: result['accountId'] as String? ?? '',
      previousSessionMatched: result['previousSessionMatched'] == true,
      serviceAddresses: (result['serviceAddresses'] as List? ?? [])
          .whereType<String>()
          .take(4)
          .toList(),
    );
  }

  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) => _run(
    () => _request(
      path,
      method: method,
      json: json,
      bytes: bytes,
      contentType: contentType,
    ),
  );

  Future<dynamic> _request(
    String path, {
    required String method,
    Object? json,
    List<int>? bytes,
    required String contentType,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    _clients.add(client);
    try {
      final request = await client
          .openUrl(method, Uri.parse('$baseUrl/api/v2$path'))
          .timeout(const Duration(seconds: 12));
      request.followRedirects = false;
      if (token.isNotEmpty) {
        request.headers.set('Authorization', 'Bearer $token');
      }
      final body =
          bytes ?? (json == null ? null : utf8.encode(jsonEncode(json)));
      if (body != null) {
        request.headers.set('Content-Type', contentType);
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 90),
      );
      if (response.contentLength > 14 * 1024 * 1024) {
        throw const FormatException('电脑返回内容过大。');
      }
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
      dynamic result;
      try {
        result = jsonDecode(text);
      } catch (_) {
        throw const FormatException('电脑地址未连接到迹忆服务，请检查地址和端口。');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ServiceResponseException(
          response.statusCode,
          result is Map && result['detail'] is String
              ? result['detail'] as String
              : '电脑服务暂不可用（${response.statusCode}）。',
        );
      }
      return result;
    } on SocketException {
      throw const HttpException('未连接到电脑，请确认同一 Wi-Fi、服务已启动，并检查电脑防火墙。');
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  /// Large originals are uploaded in bounded pieces. Reinitializing with the
  /// same owner/hash/size resumes the server's accepted offset after a failure.
  Future<String> uploadPhoto(List<int> bytes) async {
    const threshold = 8 * 1024 * 1024;
    if (bytes.length <= threshold) {
      final result = await request(
        '/media?kind=photo',
        method: 'POST',
        bytes: bytes,
        contentType: 'application/octet-stream',
      );
      return result['id'] as String;
    }
    if (bytes.length > 250 * 1024 * 1024) {
      throw const FormatException('单张照片最多 250 MB。');
    }
    final initialized = await request(
      '/media/uploads',
      method: 'POST',
      json: {
        'kind': 'photo',
        'size': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
      },
    );
    if (initialized is! Map) throw const FormatException('NAS 的上传响应不正确。');
    bool validId(Object? id) =>
        id is String && RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(id);
    final existing = initialized['mediaId'];
    if (existing != null) {
      if (!validId(existing)) throw const FormatException('NAS 的照片编号不正确。');
      return existing as String;
    }
    final id = initialized['id'];
    final chunkSize = initialized['chunkSize'];
    var offset = initialized['offset'];
    if (!validId(id) ||
        offset is! int ||
        offset < 0 ||
        offset > bytes.length ||
        chunkSize is! int ||
        chunkSize < 64 * 1024 ||
        chunkSize > 2 * 1024 * 1024) {
      throw const FormatException('NAS 的续传位置或分片大小不正确。');
    }
    while (offset < bytes.length) {
      final end = (offset + chunkSize).clamp(0, bytes.length).toInt();
      final result = await request(
        '/media/uploads/$id?offset=$offset',
        method: 'PUT',
        bytes: bytes.sublist(offset, end),
        contentType: 'application/octet-stream',
      );
      if (result is! Map ||
          result['offset'] is! int ||
          result['offset'] != end) {
        throw const FormatException('NAS 未确认这一段照片，请重新尝试续传。');
      }
      offset = end;
    }
    final result = await request('/media/uploads/$id/complete', method: 'POST');
    if (result is! Map || !validId(result['id'])) {
      throw const FormatException('NAS 未完成照片校验，请重试。');
    }
    return result['id'] as String;
  }

  Future<String> backup(HikeRecord route, List<CheckIn> stops) async {
    final items = <Map<String, dynamic>>[];
    final selected = stops.where((c) => c.routeId == route.id).toList();
    backupProgress?.call(0, selected.length + 1);
    for (final stop in selected) {
      final photoIds = <String>[];
      for (final path in stop.allPhotoPaths) {
        final bytes = path.startsWith('assets/')
            ? (await rootBundle.load(path)).buffer.asUint8List()
            : await File(path).readAsBytes();
        photoIds.add(await uploadPhoto(bytes));
      }
      final value = stop.toJson()
        ..remove('photoPath')
        ..remove('photoPaths');
      items.add({
        ...value,
        if (photoIds.isNotEmpty) 'photoId': photoIds.first,
        'photoIds': photoIds,
      });
      backupProgress?.call(items.length, selected.length + 1);
    }
    final result = await request(
      '/records',
      method: 'POST',
      json: {
        'id': route.id,
        'title': route.title,
        'route': route.toJson(),
        'checkIns': items,
      },
    );
    backupProgress?.call(selected.length + 1, selected.length + 1);
    return result['id'] as String;
  }

  Future<String> backupMoments(String bundleId, List<CheckIn> stops) async {
    final items = <Map<String, dynamic>>[];
    backupProgress?.call(0, stops.length + 1);
    for (final stop in stops.where((s) => s.routeId == null && !s.isDemo)) {
      final photoIds = <String>[];
      for (final path in stop.allPhotoPaths) {
        final bytes = path.startsWith('assets/')
            ? (await rootBundle.load(path)).buffer.asUint8List()
            : await File(path).readAsBytes();
        photoIds.add(await uploadPhoto(bytes));
      }
      final value = stop.toJson()
        ..remove('photoPath')
        ..remove('photoPaths');
      items.add({
        ...value,
        'routeId': null,
        if (photoIds.isNotEmpty) 'photoId': photoIds.first,
        'photoIds': photoIds,
      });
      backupProgress?.call(items.length, stops.length + 1);
    }
    final result = await request(
      '/moments',
      method: 'POST',
      json: {
        'id': bundleId,
        'recordKind': 'moments',
        'title': '独立打卡',
        'checkIns': items,
      },
    );
    backupProgress?.call(stops.length + 1, stops.length + 1);
    return result['id'] as String;
  }

  Future<List<OwnedRecord>> ownedRecords() async {
    final rows = await request('/records/owned');
    if (rows is! List) throw const FormatException('请更新电脑／NAS 服务后重试恢复。');
    return rows
        .map(
          (row) => OwnedRecord.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
  }

  Future<RestoredRecord> restoreRecord(
    String id,
    Directory staging, {
    void Function(int completed, int total)? onProgress,
  }) => _readRecord(id, staging, onProgress: onProgress);
  Future<RestoredRecord> previewRecord(String id, Directory cache) =>
      _readRecord(id, cache, original: false);
  Future<RestoredRecord> _readRecord(
    String id,
    Directory staging, {
    bool original = true,
    void Function(int completed, int total)? onProgress,
  }) async {
    final result = await request('/records/${Uri.encodeComponent(id)}/restore');
    final payload = Map<String, dynamic>.from(result['payload'] as Map);
    final moments =
        payload['recordKind'] == 'moments' || result['recordKind'] == 'moments';
    final routeJson = Map<String, dynamic>.from(payload['route'] as Map? ?? {});
    final localId = payload['id'] as String;
    if (localId.isEmpty || localId.length > 150) {
      throw const FormatException('备份记录编号不正确。');
    }
    routeJson['id'] = localId;
    routeJson['title'] = payload['title'] ?? routeJson['title'];
    // Restoring a backup never silently starts native location recording.
    if (routeJson['status'] == 'recording' || routeJson['status'] == 'paused') {
      routeJson['status'] = 'stopped';
      final points = routeJson['points'] as List? ?? [];
      routeJson['endedAt'] ??= points.isNotEmpty
          ? (points.last as Map)['timestamp']
          : routeJson['startedAt'];
    }
    final route = moments ? null : HikeRecord.fromJson(routeJson);
    final rows = payload['checkIns'] as List? ?? [];
    if (rows.length > 200 || (route?.points.length ?? 0) > 50000) {
      throw const FormatException('备份内容超过当前恢复限制。');
    }
    await staging.create(recursive: true);
    final stops = <CheckIn>[];
    onProgress?.call(0, rows.length);
    for (final raw in rows) {
      final row = Map<String, dynamic>.from(raw as Map);
      row.remove('photoPath');
      row.remove('photoPaths');
      row['routeId'] = moments ? null : localId;
      final photoId = row.remove('photoId');
      final ids = <dynamic>{
        ?photoId,
        ...(row.remove('photoIds') as List? ?? []),
      };
      if (ids.length > 9) throw const FormatException('单条打卡最多恢复 9 张照片。');
      final paths = <String>[];
      for (final id in ids) {
        if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(id)) {
          throw const FormatException('备份照片编号不正确。');
        }
        paths.add(await _downloadPhoto(id, staging, original: original));
      }
      row['photoPaths'] = paths;
      if (paths.isNotEmpty) row['photoPath'] = paths.first;
      stops.add(CheckIn.fromJson(row));
      onProgress?.call(stops.length, rows.length);
    }
    return RestoredRecord(
      route,
      stops,
      recordKind: moments ? 'moments' : 'route',
    );
  }

  Future<List<Map<String, dynamic>>> shares() async {
    final rows = await request('/shares') as List;
    return rows.map((row) {
      final share = Map<String, dynamic>.from(row as Map);
      final path = share['path'];
      if (path is String && path.startsWith('/r/')) {
        share['url'] = '$baseUrl$path';
        share['external'] = baseUrl.startsWith('https://');
      }
      return share;
    }).toList();
  }

  Future<String> shareDiscovery(String discoveryId) async {
    final result = await request(
      '/discover/${Uri.encodeComponent(discoveryId)}/share',
      method: 'POST',
    );
    final path = result['path'];
    if (path is! String || !path.startsWith('/r/')) {
      throw const FormatException('服务器没有返回有效的发现分享链接。');
    }
    return '$baseUrl$path';
  }

  Future<void> publishDiscover(
    HikeRecord route,
    List<CheckIn> stops, {
    required List<String> selectedIds,
    bool hideEndpoints = true,
    String updateNote = '',
    List<String> attachmentIds = const [],
  }) async {
    final id = await backup(route, stops);
    await request(
      '/discover',
      method: 'POST',
      json: {
        'recordId': id,
        'selectedCheckInIds': selectedIds,
        'hideEndpoints': hideEndpoints,
        'sourceMarker': publicationFingerprint(route, stops),
        'updateNote': updateNote,
        'attachmentIds': attachmentIds,
      },
    );
  }

  Future<List<RecordStatus>> recordStatuses() async {
    final rows = await request('/records/status');
    if (rows is! List) {
      throw const FormatException('请先更新电脑端，再刷新可见范围。');
    }
    return rows
        .map(
          (row) => RecordStatus.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
  }

  Future<List<DiscoverEntry>> discoveries(Directory cache) async {
    final rows = await request('/discover') as List;
    await cache.create(recursive: true);
    final entries = <DiscoverEntry>[];
    for (final raw in rows) {
      final json = Map<String, dynamic>.from(raw as Map);
      final payload = Map<String, dynamic>.from(json['payload'] as Map);
      final photos = <String, String>{};
      for (final rawStory in payload['stories'] as List? ?? []) {
        final story = Map<String, dynamic>.from(rawStory as Map);
        final id = story['photoId'];
        if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(id)) {
          continue;
        }
        try {
          photos[id] = await _downloadPhoto(id, cache);
        } catch (_) {
          /* Route remains usable if a photo is offline. */
        }
      }
      entries.add(DiscoverEntry.fromJson(json, photos));
    }
    return entries;
  }

  Future<DiscoverEntry> discussionSnapshot(
    Map<String, dynamic> json,
    Directory cache,
  ) async {
    await cache.create(recursive: true);
    final payload = Map<String, dynamic>.from(json['payload'] as Map),
        photos = <String, String>{};
    final stories = payload['stories'] as List? ?? [];
    final ids = <String>{};
    final cover = payload['coverStoryIndex'];
    if (cover is int &&
        cover >= 0 &&
        cover < stories.length &&
        stories[cover]['photoId'] is String) {
      ids.add(stories[cover]['photoId'] as String);
    }
    ids.addAll(stories.map((s) => s['photoId']).whereType<String>());
    for (final id in ids) {
      try {
        photos[id] = await _downloadPhoto(id, cache);
      } on Object {
        /* Text remains available when a picture cannot load. */
      }
    }
    return DiscoverEntry.fromJson(json, photos);
  }

  Future<String?> originalPhoto(String id, Directory cache) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(id)) return null;
    await cache.create(recursive: true);
    return _downloadPhoto(id, cache, original: true);
  }

  Future<String> _downloadPhoto(
    String id,
    Directory cache, {
    bool original = false,
  }) => _run(() => _downloadPhotoFile(id, cache, original: original));

  Future<String> _downloadPhotoFile(
    String id,
    Directory cache, {
    required bool original,
  }) async {
    final target = File(
      '${cache.path}/${original ? 'original' : 'preview'}-$id.jpg',
    );
    if (await target.exists()) return target.path;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    _clients.add(client);
    try {
      final request = await client.getUrl(
        Uri.parse('$baseUrl/api/v2/media/$id${original ? '/original' : ''}'),
      );
      request.followRedirects = false;
      request.headers.set('Authorization', 'Bearer $token');
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      if (response.statusCode != 200 ||
          !(response.headers.contentType?.mimeType.startsWith('image/') ??
              false)) {
        throw const HttpException('原图暂不可用。');
      }
      final temporary = File('${target.path}.part');
      final sink = temporary.openWrite();
      var count = 0;
      try {
        await for (final bytes in response.timeout(
          const Duration(seconds: 30),
        )) {
          count += bytes.length;
          if (count > (original ? 250 : 40) * 1024 * 1024) {
            throw const FormatException('图片过大。');
          }
          sink.add(bytes);
        }
        await sink.close();
        if (_closed) throw StateError('账号已退出，下载已取消。');
        await temporary.rename(target.path);
      } catch (_) {
        await sink.close();
        if (await temporary.exists()) await temporary.delete();
        rethrow;
      }
      return target.path;
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<String> publish(
    HikeRecord route,
    List<CheckIn> stops, {
    bool hideEndpoints = true,
    bool includeStories = true,
  }) async {
    final payload = await ShareService.publicPayload(
      route,
      stops,
      hideEndpoints: hideEndpoints,
      includeStories: includeStories,
    );
    // Bundled tiles remain in local exports, not in the computer's media store.
    payload.remove('mapTiles');
    final result = await request(
      '/shares',
      method: 'POST',
      json: {'payload': payload, 'days': 7},
    );
    final path = result['path'] as String;
    if (!path.startsWith('/r/')) throw const FormatException('分享链接格式不正确。');
    return '$baseUrl$path';
  }
}

class ServiceResponseException extends HttpException {
  ServiceResponseException(this.statusCode, String message) : super(message);
  final int statusCode;
}
