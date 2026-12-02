import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Local-first storage. Nothing in this repository sends records over a network.
class JiyiRepository {
  JiyiRepository({Directory? directory}) : _providedDirectory = directory;

  final Directory? _providedDirectory;
  Directory? _directory;
  Future<void>? _initializing;
  Future<void> _writes = Future.value();
  List<CheckIn> _checkIns = [];
  List<HikeRecord> _hikes = [];
  Set<String> _favorites = {};
  Map<String, dynamic> _favoriteSync = {};
  Map<String, dynamic> get favoriteSync => Map.unmodifiable(_favoriteSync);
  bool _loadedFromBackup = false;

  String? get directoryPath => _directory?.path;
  List<CheckIn> get checkIns => List.unmodifiable(_checkIns);
  List<HikeRecord> get hikes => List.unmodifiable(_hikes);
  Set<String> get favorites => Set.unmodifiable(_favorites);
  String? recoveryMessage;

  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    final documents =
        _providedDirectory ?? await getApplicationDocumentsDirectory();
    _directory = Directory(
      '${documents.path}${Platform.pathSeparator}jiyi_demo',
    );
    await _directory!.create(recursive: true);
    await Directory(
      '${_directory!.path}${Platform.pathSeparator}photos',
    ).create();
    final primary = _file('records.json');
    final backup = _file('records.backup.json');
    bool loaded = false;
    for (final file in [primary, backup]) {
      if (!await file.exists()) continue;
      try {
        final json =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        if (json['schemaVersion'] != 1) {
          throw const FormatException('Unknown record format');
        }
        final checkIns = (json['checkIns'] as List)
            .map((e) => CheckIn.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        final hikes = (json['hikes'] as List)
            .map(
              (e) => HikeRecord.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList();
        final favorites = (json['favorites'] as List? ?? [])
            .cast<String>()
            .toSet();
        _checkIns = checkIns;
        _hikes = hikes;
        _favorites = favorites;
        _favoriteSync = Map<String, dynamic>.from(
          json['favoriteSync'] as Map? ?? {},
        );
        loaded = true;
        if (file.path == backup.path) {
          _loadedFromBackup = true;
          recoveryMessage = '记录文件异常，已从上一次备份恢复。';
        }
        break;
      } on FormatException {
        recoveryMessage = '记录文件异常，正在尝试读取备份。';
      } on TypeError {
        recoveryMessage = '记录格式异常，正在尝试读取备份。';
      }
    }
    if (!loaded) {
      if (await primary.exists() || await backup.exists()) {
        // Preserve damaged files; never replace a user's unreadable records with seeds.
        throw const FileSystemException('本地记录无法读取，请保留应用数据后再排查。');
      }
      await _seedDemo();
      await _persist();
    }
  }

  File _file(String name) =>
      File('${_directory!.path}${Platform.pathSeparator}$name');

  Future<void> _seedDemo() async {
    final json =
        jsonDecode(await rootBundle.loadString('assets/demo_route.json'))
            as Map<String, dynamic>;
    final coordinates = (json['coordinates'] as List).cast<List>();
    final startedAt = DateTime.utc(2026, 11, 3, 1);
    final points = <GeoSample>[];
    double meters = 0;
    for (final coordinate in coordinates) {
      final p = GeoSample(
        latitude: (coordinate[1] as num).toDouble(),
        longitude: (coordinate[0] as num).toDouble(),
        timestamp: startedAt.add(
          Duration(milliseconds: (meters / 1.1 * 1000).round()),
        ),
        provider: 'osm-demo',
      );
      if (points.isNotEmpty) meters += HikeRecord.between(points.last, p);
      points.add(
        GeoSample(
          latitude: p.latitude,
          longitude: p.longitude,
          timestamp: startedAt.add(
            Duration(milliseconds: (meters / 1.1 * 1000).round()),
          ),
          provider: 'osm-demo',
        ),
      );
    }
    const id = 'demo-hike-hangzhou';
    _hikes = [
      HikeRecord(
        id: id,
        title: '山里慢慢走',
        startedAt: startedAt,
        endedAt: points.last.timestamp,
        points: points,
        elapsedSeconds: 0,
        isDemo: true,
      ),
    ];
    final cumulative = [0.0];
    for (int i = 1; i < points.length; i++) {
      cumulative.add(
        cumulative.last + HikeRecord.between(points[i - 1], points[i]),
      );
    }
    final demo = [
      ['山风经过的地方', '拐过弯，整片山谷忽然出现在眼前。想在这里多站一会儿。', 'demo-image-01.jpg', 0.2],
      ['树影里的一次偶遇', '遇见一位拍鸟的大叔，听他讲山里的故事，脚步也跟着慢了下来。', 'demo-image-02.jpg', 0.5],
      ['把这一段留给发呆', '找个安静的地方坐下来。一杯热茶，是今天最喜欢的小事。', 'bg-masthead.jpg', 0.8],
    ];
    _checkIns = List.generate(demo.length, (i) {
      final entry = demo[i];
      final index = cumulative.indexWhere(
        (distance) => distance >= cumulative.last * (entry[3] as double),
      );
      return CheckIn(
        id: 'demo-checkin-$i',
        title: entry[0] as String,
        note: entry[1] as String,
        photoPath: 'assets/photos/${entry[2]}',
        location: points[index],
        createdAt: points[index].timestamp,
        routeId: id,
        isDemo: true,
      );
    });
  }

  Future<void> _persist() async {
    final json = jsonEncode({
      'schemaVersion': 1,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'checkIns': _checkIns.map((p) => p.toJson()).toList(),
      'hikes': _hikes.map((h) => h.toJson()).toList(),
      'favorites': _favorites.toList(),
      'favoriteSync': _favoriteSync,
    });
    final primary = _file('records.json');
    final next = _file('records.next.json');
    final backup = _file('records.backup.json');
    await next.writeAsString(json, flush: true);
    if (await primary.exists()) {
      if (!_loadedFromBackup) {
        final nextBackup = _file('records.backup.next.json');
        await primary.copy(nextBackup.path);
        if (await backup.exists()) await backup.delete();
        await nextBackup.rename(backup.path);
      }
      await primary.delete();
    }
    await next.rename(primary.path);
    _loadedFromBackup = false;
  }

  Future<void> _change(void Function() mutate) {
    final action = _writes.catchError((Object _) {}).then((_) async {
      await initialize();
      final oldCheckIns = [..._checkIns];
      final oldHikes = [..._hikes];
      final oldFavorites = {..._favorites};
      final oldFavoriteSync = _favoriteSync;
      try {
        mutate();
        await _persist();
      } catch (_) {
        _checkIns = oldCheckIns;
        _hikes = oldHikes;
        _favorites = oldFavorites;
        _favoriteSync = oldFavoriteSync;
        rethrow;
      }
    });
    _writes = action;
    return action;
  }

  Future<void> saveCheckIn(CheckIn point) => _change(() {
    final index = _checkIns.indexWhere((p) => p.id == point.id);
    if (index < 0) {
      _checkIns.insert(0, point);
    } else {
      _checkIns[index] = point;
    }
  });

  Future<void> saveHike(HikeRecord hike) => _change(() {
    final index = _hikes.indexWhere((h) => h.id == hike.id);
    if (index < 0) {
      _hikes.insert(0, hike);
    } else {
      _hikes[index] = hike;
    }
  });

  /// Read and transform within the write queue so editing a title cannot
  /// replace GPS samples (or another change) written immediately beforehand.
  Future<void> updateHike(
    String id,
    HikeRecord Function(HikeRecord current) update,
  ) => _change(() {
    final index = _hikes.indexWhere((hike) => hike.id == id);
    if (index < 0) throw StateError('找不到这次徒步记录。');
    final changed = update(_hikes[index]);
    if (changed.id != id) throw StateError('不能修改徒步记录的标识。');
    _hikes[index] = changed;
  });

  Future<void> deleteCheckIn(String id) async {
    await initialize();
    final old = _checkIns.where((p) => p.id == id).firstOrNull;
    await _change(() => _checkIns.removeWhere((p) => p.id == id));
    for (final photo in old?.allPhotoPaths ?? <String>[]) {
      if (_checkIns.any((p) => p.allPhotoPaths.contains(photo))) continue;
      final photos = Directory(
        '${_directory!.path}${Platform.pathSeparator}photos',
      ).absolute.path;
      final candidate = File(photo).absolute;
      if (candidate.path.startsWith('$photos${Platform.pathSeparator}')) {
        try {
          if (await candidate.exists()) await candidate.delete();
        } on FileSystemException {
          // A leftover unused image is preferable to losing an otherwise valid record.
        }
      }
    }
  }

  Future<void> deleteHike(String id, {bool deleteMoments = true}) async {
    final removed = _checkIns.where((p) => p.routeId == id).toList();
    await _change(() {
      _hikes.removeWhere((h) => h.id == id);
      _favorites.remove(id);
      _checkIns = deleteMoments
          ? _checkIns.where((p) => p.routeId != id).toList()
          : _checkIns
                .map((p) => p.routeId == id ? p.copyWith(routeId: null) : p)
                .toList();
    });
    if (deleteMoments) {
      for (final path in removed.expand((p) => p.allPhotoPaths).toSet()) {
        if (_checkIns.any((p) => p.allPhotoPaths.contains(path))) continue;
        final file = File(path).absolute;
        final photoRoot = Directory(
          '${_directory!.path}${Platform.pathSeparator}photos',
        ).absolute.uri;
        if (file.uri.toString().startsWith(photoRoot.toString())) {
          try {
            if (await file.exists()) await file.delete();
          } on FileSystemException {
            /* metadata removal remains committed */
          }
        }
      }
    }
  }

  Future<void> toggleFavorite(String id) => _change(() {
    if (!_favorites.remove(id)) _favorites.add(id);
  });
  Future<void> saveFavoriteState(
    Set<String> favorites,
    Map<String, dynamic> state,
  ) => _change(() {
    _favorites = {...favorites};
    _favoriteSync = state;
  });

  /// Commit the whole selection together, then remove only app-owned images
  /// which no surviving moment references (including shared photo files).
  Future<void> deleteSelection({
    Set<String> routes = const {},
    Set<String> moments = const {},
  }) async {
    final removed = _checkIns
        .where(
          (p) =>
              !p.isDemo &&
              (moments.contains(p.id) || routes.contains(p.routeId)),
        )
        .toList();
    await _change(() {
      _hikes.removeWhere((r) => !r.isDemo && routes.contains(r.id));
      final removedIds = removed.map((s) => s.id).toSet();
      _checkIns.removeWhere((p) => removedIds.contains(p.id));
      _favorites.removeAll(routes);
    });
    final root = Directory(
      '${_directory!.path}/photos',
    ).absolute.uri.toString();
    for (final path in removed.expand((s) => s.allPhotoPaths).toSet()) {
      final file = File(path).absolute;
      if (!file.uri.toString().startsWith(root) ||
          _checkIns.any((p) => p.allPhotoPaths.contains(path))) {
        continue;
      }
      if (await file.exists()) await file.delete();
    }
  }

  /// The known app data directory is the only deletion boundary. Links are
  /// deleted as links; recursive deletion never follows them outside this root.
  Future<void> clearUserData() async {
    await _writes.catchError((Object _) {});
    final root = _directory!.absolute;
    if (root.uri.pathSegments.where((s) => s.isNotEmpty).last != 'jiyi_demo') {
      throw StateError('本地数据目录校验失败。');
    }
    await for (final item in root.list(followLinks: false)) {
      // Device connection addresses are not an account cache. They contain no
      // token, password, username or journal data and survive account changes.
      if (item is File && item.uri.pathSegments.last == 'device-settings.json') continue;
      if (!item.absolute.uri.toString().startsWith(root.uri.toString())) {
        throw StateError('拒绝清理数据目录之外的文件。');
      }
      await item.delete(recursive: true);
    }
    _favorites.clear();
    _favoriteSync = {};
    await _seedDemo();
    await Directory('${root.path}/photos').create();
    _loadedFromBackup = true; // Never retain the previous account as a backup.
    recoveryMessage = null;
    await _persist();
  }

  /// All route and check-in changes commit in one write. Existing local data is
  /// kept by default; restoring cannot replace an active recording.
  Future<bool> restoreHike(
    HikeRecord hike,
    List<CheckIn> stops, {
    bool replaceExisting = false,
  }) async {
    var restored = false;
    await _change(() {
      final index = _hikes.indexWhere((h) => h.id == hike.id);
      if (index >= 0 && _hikes[index].isActive) {
        throw StateError('正在记录的徒步不能被恢复覆盖。');
      }
      if (index >= 0 && !replaceExisting) return;
      final remaining = _checkIns
          .where((s) => !(replaceExisting && s.routeId == hike.id))
          .toList();
      final mapping = <String, String>{};
      final imported = <CheckIn>[];
      for (final stop in stops) {
        if (mapping.containsKey(stop.id)) continue;
        final stable =
            'restored-${sha256.convert(utf8.encode('${hike.id}\n${stop.id}'))}';
        final existing = remaining
            .where(
              (p) =>
                  p.id == stop.id ||
                  p.id == stable ||
                  (p.routeId == null &&
                      p.createdAt == stop.createdAt &&
                      p.title == stop.title &&
                      p.note == stop.note &&
                      p.location?.latitude == stop.location?.latitude &&
                      p.location?.longitude == stop.location?.longitude),
            )
            .firstOrNull;
        var id = stop.id;
        if (existing != null &&
            ((existing.routeId != null && existing.routeId != hike.id) ||
                (existing.routeId == null &&
                    (existing.createdAt != stop.createdAt ||
                        existing.title != stop.title ||
                        existing.note != stop.note)))) {
          id = stable;
        } else if (existing != null) {
          id = existing.id;
        }
        remaining.removeWhere(
          (p) => p.id == id && (p.routeId == null || p.routeId == hike.id),
        );
        mapping[stop.id] = id;
        imported.add(
          CheckIn.fromJson({...stop.toJson(), 'id': id, 'routeId': hike.id}),
        );
      }
      final json = hike.toJson();
      if (json['coverCheckInId'] is String) {
        json['coverCheckInId'] =
            mapping[json['coverCheckInId']] ?? json['coverCheckInId'];
      }
      if (json['storyOrder'] is List) {
        json['storyOrder'] = (json['storyOrder'] as List)
            .map((id) => mapping[id] ?? id)
            .toList();
      }
      final ready = HikeRecord.fromJson(json);
      if (index < 0) {
        _hikes.insert(0, ready);
      } else {
        _hikes[index] = ready;
      }
      _checkIns = [...remaining, ...imported];
      restored = true;
    });
    return restored;
  }

  Future<bool> restoreMoments(
    List<CheckIn> stops, {
    bool replaceExisting = false,
  }) async {
    var changed = false;
    await _change(() {
      for (final stop in stops) {
        final index = _checkIns.indexWhere((s) => s.id == stop.id);
        if (index >= 0 && !replaceExisting) continue;
        if (index >= 0 && _checkIns[index].routeId != null) {
          final value = CheckIn.fromJson({
            ...stop.toJson(),
            'id':
                'restored-moment-${sha256.convert(utf8.encode('${stop.id}\n${stop.createdAt.toIso8601String()}'))}',
            'routeId': null,
          });
          final prior = _checkIns.indexWhere((p) => p.id == value.id);
          if (prior >= 0) {
            _checkIns[prior] = value;
          } else {
            _checkIns.add(value);
          }
        } else if (index >= 0) {
          _checkIns[index] = stop.copyWith(routeId: null);
        } else {
          _checkIns.add(stop.copyWith(routeId: null));
        }
        changed = true;
      }
    });
    return changed;
  }

  Future<String> importPhoto(String sourcePath) async {
    await initialize();
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw const FileSystemException('所选照片已无法读取，请重新选择。');
    }
    final suffix = sourcePath.split('.').last.toLowerCase();
    final extension = ['jpg', 'jpeg', 'png', 'webp', 'heic'].contains(suffix)
        ? suffix
        : 'jpg';
    final id = (await sha256.bind(source.openRead()).first).toString();
    final destination =
        '${_directory!.path}${Platform.pathSeparator}photos${Platform.pathSeparator}$id.$extension';
    if (!await File(destination).exists()) await source.copy(destination);
    return destination;
  }

  Future<void> flush() async {
    await initialize();
    await _writes;
  }
}
