import 'dart:convert';
import 'dart:io';

import '../models.dart';
import 'discover_entry.dart';

/// Explicitly saved, selected public snapshots, separate from private records.
/// Stores reference geometry and pictures, never downloads a road basemap.
class OfflineRouteStore {
  OfflineRouteStore(this.directory);
  final Directory directory;

  String _key(String id) =>
      base64Url.encode(utf8.encode(id)).replaceAll('=', '');

  Future<void> _removeDirectory(Directory target) async {
    final root = directory.absolute.path;
    final path = target.absolute.path;
    if (!path.startsWith('$root${Platform.pathSeparator}') &&
        !path.startsWith('$root/')) {
      throw const FileSystemException('离线目录不正确。');
    }
    if (await target.exists()) await target.delete(recursive: true);
  }

  Future<List<DiscoverEntry>> load() async {
    if (!await directory.exists()) return [];
    final entries = <DiscoverEntry>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! Directory || entity.path.endsWith('.part')) continue;
      if (entity.path.endsWith('.previous') &&
          await Directory(
            entity.path.substring(0, entity.path.length - '.previous'.length),
          ).exists()) {
        continue;
      }
      try {
        final file = File('${entity.path}/route.json');
        if (!await file.exists() || await file.length() > 12 * 1024 * 1024) {
          continue;
        }
        final data = jsonDecode(await file.readAsString()) as Map;
        if (data['version'] != 1) continue;
        final stops = <CheckIn>[];
        for (final raw in data['stops'] as List) {
          final json = Map<String, dynamic>.from(raw as Map);
          String resolve(String photo) {
            if (!RegExp(
              r'^photo-[0-9]+(?:-[0-9]+)?\.(jpg|png|webp|jpeg|heic)$',
            ).hasMatch(photo)) {
              throw const FormatException('离线照片路径不正确。');
            }
            return '${entity.path}/$photo';
          }

          if (json['photoPath'] is String) {
            json['photoPath'] = resolve(json['photoPath'] as String);
          }
          json['photoPaths'] = (json['photoPaths'] as List? ?? [])
              .whereType<String>()
              .map(resolve)
              .toList();
          stops.add(CheckIn.fromJson(json));
        }
        entries.add(
          DiscoverEntry(
            id: data['id'] as String,
            author: data['author'] as String,
            own: false,
            route: HikeRecord.fromJson(
              Map<String, dynamic>.from(data['route'] as Map),
            ),
            stops: stops,
            distanceMeters: (data['distanceMeters'] as num).toDouble(),
            photoIds: const {},
            revision: (data['revision'] as num?)?.toInt() ?? 1,
            ascentMeters: (data['ascentMeters'] as num?)?.toDouble(),
            publishedAt: DateTime.tryParse('${data['publishedAt']}'),
          ),
        );
      } catch (_) {
        // One incomplete/corrupt download must not hide other saved routes.
      }
    }
    return entries;
  }

  Future<void> save(
    DiscoverEntry entry, {
    Future<String?> Function(String mediaId)? loadMissingPhoto,
    bool Function()? isCurrent,
  }) async {
    if (entry.id.isEmpty || entry.id.length > 150) {
      throw const FormatException('路线编号不正确。');
    }
    await directory.create(recursive: true);
    final target = Directory('${directory.path}/${_key(entry.id)}');
    final stage = Directory(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    await stage.create();
    try {
      final stops = <Map<String, dynamic>>[];
      for (final (index, stop) in entry.stops.indexed) {
        final photos = stop.allPhotoPaths.toList();
        final mediaId = entry.photoIds[stop.id];
        if ((photos.isEmpty || !await File(photos.first).exists()) &&
            mediaId != null) {
          final photo = await loadMissingPhoto?.call(mediaId);
          if (photo == null) {
            throw const FileSystemException('照片未能下载完整，请联网后重试。');
          }
          photos.clear();
          photos.add(photo);
        }
        final json = stop.toJson();
        final names = <String>[];
        for (final (photoIndex, photo) in photos.indexed) {
          final source = File(photo);
          final extension = photo.split('.').last.toLowerCase();
          final suffix =
              ['jpg', 'png', 'webp', 'jpeg', 'heic'].contains(extension)
              ? extension
              : 'jpg';
          final name = 'photo-$index-$photoIndex.$suffix';
          await source.copy('${stage.path}/$name');
          names.add(name);
        }
        json['photoPath'] = names.firstOrNull;
        json['photoPaths'] = names;
        stops.add(json);
      }
      await File('${stage.path}/route.json').writeAsString(
        jsonEncode({
          'version': 1,
          'id': entry.id,
          'author': entry.author,
          'revision': entry.revision,
          'ascentMeters': entry.ascentMeters,
          'publishedAt': entry.publishedAt?.toIso8601String(),
          'route': entry.route.toJson(),
          'stops': stops,
          'distanceMeters': entry.distanceMeters,
        }),
        flush: true,
      );
      if (isCurrent != null && !isCurrent()) throw StateError('账号已改变，下载已取消。');
      // Replace only after the entire new snapshot has been saved successfully.
      final previous = Directory('${target.path}.previous');
      if (await previous.exists() && !await target.exists()) {
        await previous.rename(target.path);
      } else {
        await _removeDirectory(previous);
      }
      if (await target.exists()) await target.rename(previous.path);
      try {
        await stage.rename(target.path);
      } catch (_) {
        if (await previous.exists()) await previous.rename(target.path);
        rethrow;
      }
      await _removeDirectory(previous);
    } finally {
      await _removeDirectory(stage);
    }
  }

  Future<void> remove(String id) async {
    if (id.isEmpty || id.length > 150) throw const FormatException('路线编号不正确。');
    final target = Directory('${directory.path}/${_key(id)}');
    await _removeDirectory(target);
    await _removeDirectory(Directory('${target.path}.previous'));
  }
}
