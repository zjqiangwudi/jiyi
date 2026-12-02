import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image_picker/image_picker.dart';

import 'models.dart';
import 'repository.dart';
import 'services/platform_bridge.dart';
import 'services/computer_service.dart';
import 'services/discover_entry.dart';
import 'services/record_status.dart';
import 'services/backup_entry.dart';
import 'services/gallery_preferences.dart';
import 'services/desktop_widget_bridge.dart';
import 'services/account_favorite.dart';

part 'services/account_sync.dart';
part 'services/service_endpoints.dart';

class AppController extends ChangeNotifier {
  final JiyiRepository repository;
  final galleryPreferences = GalleryPreferences();
  AppController(this.repository);

  bool ready = false;
  String? failure;
  String? trackingWarning;
  GeoSample? currentLocation;
  String? recoveredPhoto;
  String shareBaseUrl = const String.fromEnvironment('SHARE_BASE_URL');
  ComputerService? computer;
  bool loggingOut = false;
  bool logoutPending = false;
  bool changingService = false;
  List<ServerEndpoint> serviceEndpoints = [];
  final Set<String> ignoredServiceEndpoints = {};
  String savedServiceAddress = '';
  Future<void> _deviceSettingsWrites = Future.value();
  Future<void> _settingsWrites = Future.value();
  Future<void> _writeSettings(Map<String, dynamic> value) {
    final snapshot = jsonEncode(value);
    final action = _settingsWrites
        .catchError((Object _) {})
        .then(
          (_) => File(
            '${repository.directoryPath}/settings.json',
          ).writeAsString(snapshot, flush: true),
        );
    _settingsWrites = action.then((_) {});
    return _settingsWrites;
  }

  int _sessionRevision = 0;
  final Map<String, AccountFavorite> accountFavorites = {};
  final Map<String, Map<String, dynamic>> _favoritePending = {};
  final Set<String> favoriteBusy = {};
  String? _favoriteLoadedScope, favoriteSyncError;
  Future<bool>? _favoriteSyncTask;
  Future<void>? _accountSyncTask;
  bool accountSyncing = false;
  String? accountSyncMessage, accountSyncError;
  int syncCompleted = 0, syncTotal = 0;
  bool _restorePending = false, _syncRestoring = false;
  Timer? _syncNotice;
  int get pendingFavoritesCount => _favoritePending.length;
  double? get accountSyncProgress => !_syncRestoring || syncTotal == 0
      ? null
      : ((syncCompleted + (transferProgress ?? 0)) / syncTotal).clamp(0, 1);
  bool get signedIn =>
      computer != null &&
      computer!.token.isNotEmpty &&
      !loggingOut &&
      !logoutPending;
  void requireLogin() {
    if (!signedIn) throw StateError('请先在“我的”登录电脑／NAS 账号，再使用此功能。');
  }

  final Set<Future<void>> _localTransfers = {};
  Future<void> withLocalFiles(Future<void> Function() work) async {
    requireLogin();
    final task = work();
    _localTransfers.add(task);
    try {
      await task;
    } finally {
      _localTransfers.remove(task);
    }
  }

  List<DiscoverEntry> discoveries = [];
  bool loadingDiscoveries = false;
  Completer<void>? _discoverDone;
  String? discoverError;
  Map<String, RecordStatus> recordStatuses = {};
  bool loadingRecordStatuses = false;
  bool recordStatusesLoaded = false;
  String? recordStatusError;
  Future<void>? _recordStatusPending;
  ComputerService? _recordStatusConnection;
  bool _disposed = false;
  Timer? _poll;
  bool _syncing = false;
  String _snapshotKey = '';
  String? _pendingId;
  final Map<String, Map<String, BackupEntry>> _backupAccounts = {};
  final Map<String, bool> _autoBackupAccounts = {};
  bool _backupStateLoaded = false;
  Future<void> _backupStateWrites = Future.value();
  Future<void> _backupTransfers = Future.value();
  final Map<String, Future<void>> _backupInFlight = {};
  Timer? _backupRetry;
  bool _retryingBackups = false;
  String _momentsBackupId =
      'moments-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
  String? transferRouteId;
  String? transferMessage;
  double? transferProgress;

  String? get _backupScope =>
      computer == null ? null : '${computer!.baseUrl}\n${computer!.name}';
  bool get autoBackup => _autoBackupAccounts[_backupScope] ?? false;
  Map<String, BackupEntry> get backupEntries =>
      Map.unmodifiable(_backupAccounts[_backupScope] ?? {});
  bool get transferring => transferRouteId != null;
  List<CheckIn> get standaloneMoments =>
      checkIns.where((s) => s.routeId == null && !s.isDemo).toList();
  String get momentsBackupId => _momentsBackupId;
  int get pendingBackupCount => backupEntries.values
      .where(
        (e) =>
            e.status == 'queued' ||
            e.status == 'failed' ||
            e.status == 'uploading',
      )
      .length;

  List<CheckIn> get checkIns => repository.checkIns;
  void refresh() => notifyListeners();
  List<HikeRecord> get hikes => repository.hikes;
  HikeRecord? get activeHike {
    for (final route in hikes) {
      if (route.isActive && !route.isDemo) return route;
    }
    return null;
  }

  HikeRecord? routeById(String? id) {
    for (final route in hikes) {
      if (route.id == id) return route;
    }
    return null;
  }

  List<CheckIn> stopsFor(String id) =>
      checkIns.where((p) => p.routeId == id).toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  Future<void> initialize() async {
    if (ready) return;
    var savedSession = false;
    try {
      await repository.initialize();
      await _loadDeviceSettings();
      final directory = repository.directoryPath;
      if (directory != null) {
        await galleryPreferences.load(directory);
        final file = File('$directory/settings.json');
        if (await file.exists()) {
          final settings = jsonDecode(await file.readAsString()) as Map;
          logoutPending = settings['logoutPending'] == true;
          _restorePending = settings['restorePending'] == true;
          shareBaseUrl = settings['shareBaseUrl'] as String? ?? shareBaseUrl;
          if (settings['computer'] is Map) {
            try {
              computer = ComputerService.fromJson(
                Map<String, dynamic>.from(settings['computer'] as Map),
              );
              ComputerService.validateAddress(computer!.baseUrl);
              savedSession = true;
            } on Object {
              // A damaged remote connection must not prevent local hiking records opening.
              computer = null;
            }
          }
        }
      }
      if (logoutPending) await logout();
      if (computer != null) {
        await _rememberEndpoint(
          computer!.baseUrl,
          instanceId: computer!.instanceId,
        );
      }
      await _loadBackupState();
      await DesktopWidgetBridge.prepare(computer);
      await syncTracking();
      try {
        final response = await ImagePicker().retrieveLostData();
        if (response.files?.isNotEmpty ?? false) {
          recoveredPhoto = response.files!.first.path;
        }
      } catch (_) {
        // A missing photo picker on a test host does not prevent local records.
      }
      ready = true;
      failure = null;
      unawaited(loadRecordStatuses());
      if (savedSession && signedIn) {
        unawaited(refreshServiceEntrances());
        unawaited(synchronizeAccount(restoreMissing: _restorePending));
      }
      unawaited(retryBackups(onlyDue: true));
      _backupRetry ??= Timer.periodic(const Duration(minutes: 1), (_) {
        unawaited(retryBackups(onlyDue: true));
        if (signedIn && pendingFavoritesCount > 0) {
          unawaited(synchronizeFavorites());
        }
      });
      _poll ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => syncTracking(),
      );
    } catch (error) {
      failure = '本地记录暂时无法打开：$error';
    }
    notifyListeners();
  }

  Future<GeoSample?> locate() async {
    final permitted = await PlatformBridge.ensureLocationPermission();
    if (!permitted) throw StateError('需要定位权限才能保存当前位置，可在系统设置中允许。');
    final map = await PlatformBridge.currentPosition();
    if (map == null) throw StateError('还没有获取到位置，请到开阔处重试。');
    final location = GeoSample.fromJson(map);
    if (!location.valid) throw StateError('当前定位无效，请稍后重试。');
    currentLocation = location;
    notifyListeners();
    return location;
  }

  Future<void> startHike({FollowPlan? followPlan, String? title}) =>
      withLocalFiles(() => _startHike(followPlan: followPlan, title: title));
  Future<void> _startHike({FollowPlan? followPlan, String? title}) async {
    requireLogin();
    final connection = computer;
    if (activeHike != null) throw StateError('请先结束当前徒步，再开始新的路线。');
    final customTitle = title == null ? null : _validatedTitle(title);
    if (!await PlatformBridge.ensureLocationPermission()) {
      throw StateError('请允许定位后再开始徒步。');
    }
    if (loggingOut || !identical(connection, computer)) {
      throw StateError('账号已退出，请重新登录。');
    }
    final now = DateTime.now();
    final id =
        'walk-${now.microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
    _pendingId = id;
    await PlatformBridge.startRecording(id);
    if (loggingOut || !identical(connection, computer)) {
      throw StateError('账号已退出，记录已取消。');
    }
    await repository.saveHike(
      HikeRecord(
        id: id,
        title:
            customTitle ??
            (followPlan == null
                ? '${now.month}月${now.day}日的徒步'
                : '跟走 · ${followPlan.title}'),
        startedAt: now,
        status: 'recording',
        followPlan: followPlan,
      ),
    );
    trackingWarning = null;
    notifyListeners();
    await syncTracking();
  }

  static String _validatedTitle(String title) {
    final value = title.trim();
    if (value.isEmpty) throw StateError('徒步名称不能为空。');
    if (value.runes.length > 60) throw StateError('徒步名称最多 60 个字。');
    return value;
  }

  Future<void> renameHike(String id, String title) async {
    final value = _validatedTitle(title);
    await repository.updateHike(
      id,
      (current) => current.copyWith(title: value),
    );
    notifyListeners();
    await recordEdited(id);
  }

  Future<void> pauseOrResume() async {
    final route = activeHike;
    if (route == null) return;
    if (route.status == 'paused') {
      await PlatformBridge.resumeRecording();
    } else {
      await PlatformBridge.pauseRecording();
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await syncTracking();
  }

  Future<HikeRecord?> finishHike() async {
    final before = activeHike;
    if (before == null) return null;
    await PlatformBridge.stopRecording();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await syncTracking();
    var route = routeById(before.id)!;
    if (route.isActive) {
      await repository.updateHike(
        before.id,
        (current) => current.isActive
            ? current.copyWith(status: 'stopped', endedAt: DateTime.now())
            : current,
      );
      route = routeById(before.id)!;
    }
    notifyListeners();
    await recordEdited(route.id);
    return route;
  }

  Future<void> syncTracking() async {
    if (_syncing || loggingOut || logoutPending) return;
    final revision = _sessionRevision;
    _syncing = true;
    try {
      final raw = await PlatformBridge.snapshot();
      if (loggingOut || revision != _sessionRevision) return;
      if (raw == null || raw['id'] == null) return;
      final id = raw['id'] as String;
      if (_pendingId != null && _pendingId != id) return;
      _pendingId = null;
      final key =
          '$id:${raw['status']}:${raw['elapsedSeconds']}:${(raw['points'] as List?)?.length}:${raw['serviceRunning']}';
      if (key == _snapshotKey) return;
      final old = routeById(id);
      if (raw['status'] == 'stopped' && old == null) return;
      final samples = (raw['points'] as List? ?? [])
          .map((p) => GeoSample.fromJson(Map<String, dynamic>.from(p as Map)))
          .where((p) => p.valid)
          .toList();
      var status = raw['status'] as String? ?? 'paused';
      final interrupted =
          raw['serviceRunning'] == false && status == 'recording';
      if (interrupted) status = 'paused';
      final startedAt =
          DateTime.tryParse(raw['startedAt']?.toString() ?? '') ??
          old?.startedAt ??
          DateTime.now();
      HikeRecord fromSnapshot(HikeRecord? latest) => HikeRecord(
        id: id,
        title: latest?.title ?? '${startedAt.month}月${startedAt.day}日的徒步',
        startedAt: startedAt,
        endedAt: status == 'stopped' ? latest?.endedAt ?? DateTime.now() : null,
        points: samples,
        elapsedSeconds: interrupted && latest != null
            ? latest.elapsedSeconds
            : (raw['elapsedSeconds'] as num?)?.toInt() ?? 0,
        status: status,
        followPlan: latest?.followPlan,
        description: latest?.description ?? '',
        difficulty: latest?.difficulty ?? '',
        terrain: latest?.terrain ?? '',
        transport: latest?.transport ?? '',
        supplies: latest?.supplies ?? '',
        coverCheckInId: latest?.coverCheckInId,
        storyOrder: latest?.storyOrder ?? [],
      );
      if (old == null) {
        await repository.saveHike(fromSnapshot(null));
      } else {
        await repository.updateHike(id, fromSnapshot);
      }
      _snapshotKey = key;
      if (samples.isNotEmpty) currentLocation = samples.last;
      trackingWarning = interrupted
          ? '发现一段未结束的记录，点“继续”恢复采集。'
          : raw['warning'] as String?;
      notifyListeners();
    } catch (error) {
      if (activeHike != null) {
        trackingWarning = '记录状态暂时无法刷新：$error';
        notifyListeners();
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> addCheckIn({
    required String title,
    required String note,
    String? photoPath,
    List<String> photoPaths = const [],
    GeoSample? location,
  }) => withLocalFiles(
    () => _addCheckIn(
      title: title,
      note: note,
      photoPath: photoPath,
      photoPaths: photoPaths,
      location: location,
    ),
  );
  Future<void> _addCheckIn({
    required String title,
    required String note,
    String? photoPath,
    List<String> photoPaths = const [],
    GeoSample? location,
  }) async {
    requireLogin();
    final connection = computer;
    final sources = <String>{?photoPath, ...photoPaths};
    if (sources.length > 9) throw StateError('一次打卡最多保存 9 张照片。');
    final permanentPhotos = <String>[];
    for (final source in sources) {
      permanentPhotos.add(await repository.importPhoto(source));
    }
    if (loggingOut || !identical(connection, computer)) {
      throw StateError('账号已退出，未保存打卡。');
    }
    final now = DateTime.now();
    await repository.saveCheckIn(
      CheckIn(
        id: 'moment-${now.microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}',
        title: title.trim().isEmpty ? '路上的一刻' : title.trim(),
        note: note.trim(),
        photoPath: permanentPhotos.firstOrNull,
        photoPaths: permanentPhotos,
        location: location,
        createdAt: now,
        routeId: activeHike?.id,
      ),
    );
    recoveredPhoto = null;
    notifyListeners();
    await recordEdited(activeHike?.id);
  }

  Future<void> removeCheckIn(String id) async {
    final routeId = checkIns.where((s) => s.id == id).firstOrNull?.routeId;
    await repository.deleteCheckIn(id);
    notifyListeners();
    await recordEdited(routeId);
  }

  Future<void> removeRoute(String id) async {
    if (activeHike?.id == id) throw StateError('请先结束当前徒步。');
    await repository.deleteHike(id);
    for (final entries in _backupAccounts.values) {
      entries.remove(id);
    }
    await _saveBackupState();
    notifyListeners();
  }

  Future<FavoriteChange> toggleFavorite(
    String id, {
    String? title,
    String? author,
  }) => changeFavorite(id, title: title, author: author);

  Future<void> updateShareServer(String value) async {
    final url = value.trim().replaceAll(RegExp(r'/+$'), '');
    if (url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw StateError('请输入完整的 http:// 或 https:// 服务地址。');
      }
    }
    final directory = repository.directoryPath;
    if (directory == null) throw StateError('本地存储尚未准备好。');
    if (loggingOut || logoutPending) throw StateError('正在退出账号，请稍候。');
    await _writeSettings({
      'shareBaseUrl': url,
      'computer': computer?.toJson(),
      'restorePending': _restorePending,
    });
    shareBaseUrl = url;
    notifyListeners();
  }

  Future<void> setComputer(
    ComputerService? connection, {
    bool synchronize = true,
  }) async {
    if (loggingOut || logoutPending) throw StateError('请先完成本机数据清理，再登录。');
    final directory = repository.directoryPath;
    if (directory == null) throw StateError('本地存储尚未准备好。');
    await _writeSettings({
      'shareBaseUrl': shareBaseUrl,
      'computer': connection?.toJson(),
      'restorePending': connection != null && (synchronize || _restorePending),
    });
    _sessionRevision++;
    computer = connection;
    if (connection != null) {
      for (final address in connection.serviceAddresses) {
        if (ignoredServiceEndpoints.contains(address)) continue;
        try {
          await _rememberEndpoint(
            ComputerService.validateAddress(address),
            instanceId: connection.instanceId,
          );
        } on FormatException {
          /* Keep the verified login address. */
        }
      }
    }
    if (connection != null) {
      ignoredServiceEndpoints.remove(connection.baseUrl);
      await _rememberEndpoint(
        connection.baseUrl,
        instanceId: connection.instanceId,
      );
    }
    discoveries = [];
    await DesktopWidgetBridge.prepare(connection);
    await _loadBackupState();
    recordStatuses = {};
    recordStatusesLoaded = false;
    recordStatusError = null;
    loadingRecordStatuses = false;
    _recordStatusPending = null;
    _recordStatusConnection = null;
    notifyListeners();
    unawaited(loadRecordStatuses());
    if (connection != null && synchronize) unawaited(synchronizeAccount());
  }

  Future<void> deleteBatch({
    Set<String> routes = const {},
    Set<String> moments = const {},
  }) async {
    requireLogin();
    if (transferring) throw StateError('请等待当前备份或恢复完成后再删除。');
    if (activeHike != null && routes.contains(activeHike!.id)) {
      throw StateError('请先结束正在记录的徒步。');
    }
    final affected = checkIns
        .where((s) => moments.contains(s.id))
        .map((s) => s.routeId)
        .toSet();
    await repository.deleteSelection(routes: routes, moments: moments);
    for (final entries in _backupAccounts.values) {
      for (final id in routes) {
        entries.remove(id);
      }
    }
    await _saveBackupState();
    notifyListeners();
    for (final id in affected) {
      await recordEdited(id);
    }
  }

  Future<void> logout({bool discardUnsyncedFavorites = false}) async {
    if (changingService) throw StateError('正在切换服务地址，请稍候。');
    if (loggingOut) return;
    if (accountSyncing) throw StateError('正在同步账号，请等待同步完成后再退出。');
    if (transferring) throw StateError('请等待当前备份或恢复完成，再退出账号。');
    if (!discardUnsyncedFavorites && pendingFavoritesCount > 0) {
      await synchronizeFavorites();
      if (pendingFavoritesCount > 0) {
        throw StateError('还有 $pendingFavoritesCount 项收藏未同步，请联网后重试，或明确选择清空后退出。');
      }
    }
    loggingOut = true;
    _sessionRevision++;
    logoutPending = true;
    final connection = computer;
    try {
      // Durable marker prevents an interrupted logout from reopening old data.
      await _writeSettings({'computer': null, 'logoutPending': true});
      computer = null;
      discoveries = [];
      recordStatuses = {};
      currentLocation = null;
      recoveredPhoto = null;
      _pendingId = null;
      _snapshotKey = '';
      notifyListeners();
      try {
        await connection
            ?.request('/logout', method: 'POST')
            .timeout(const Duration(seconds: 3));
      } on Object {
        /* Offline logout still clears this device. */
      }
      await connection?.close();
      await _favoriteSyncTask;
      await Future.wait(
        _localTransfers.toList().map((f) => f.catchError((Object _) {})),
      );
      // Pending permission/start calls have settled before stopping the service.
      await PlatformBridge.clearLocalAccount();
      try {
        await ImagePicker().retrieveLostData();
      } on Object {
        /* Discard any previous account's picker recovery. */
      }
      if (_discoverDone != null) await _discoverDone!.future;
      await _backupTransfers.catchError((Object _) {});
      await _backupStateWrites.catchError((Object _) {});
      await galleryPreferences.clear();
      _backupAccounts.clear();
      accountFavorites.clear();
      _favoritePending.clear();
      favoriteBusy.clear();
      _favoriteLoadedScope = null;
      _syncNotice?.cancel();
      accountSyncMessage = null;
      accountSyncError = null;
      favoriteSyncError = null;
      _restorePending = false;
      _autoBackupAccounts.clear();
      _momentsBackupId =
          'moments-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
      shareBaseUrl = '';
      recordStatusesLoaded = false;
      recordStatusError = null;
      discoverError = null;
      await _deviceSettingsWrites;
      await _settingsWrites;
      await repository.clearUserData();
      logoutPending = false;
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } finally {
      loggingOut = false;
      notifyListeners();
    }
  }

  Future<void> _loadBackupState() async {
    if (_backupStateLoaded) return;
    final directory = repository.directoryPath;
    if (directory == null) return;
    _backupStateLoaded = true;
    final file = File('$directory/backup-state.json');
    if (!await file.exists()) return;
    try {
      final data = jsonDecode(await file.readAsString()) as Map;
      if (data['momentsBackupId'] is String) {
        _momentsBackupId = data['momentsBackupId'] as String;
      }
      for (final entry in (data['accounts'] as Map? ?? {}).entries) {
        final value = entry.value as Map;
        _autoBackupAccounts[entry.key as String] = value['autoBackup'] == true;
        _backupAccounts[entry.key as String] = {
          for (final raw in value['entries'] as List? ?? [])
            (raw as Map)['routeId'] as String: BackupEntry.fromJson(
              Map<String, dynamic>.from(raw),
            ),
        };
      }
    } catch (_) {
      // A damaged transfer queue must never prevent opening original records.
      // Preserve the file for diagnosis until the next explicit queue action.
    }
  }

  Future<void> _saveBackupState() {
    final directory = repository.directoryPath;
    if (directory == null) return Future.value();
    final snapshot = jsonEncode({
      'momentsBackupId': _momentsBackupId,
      'accounts': {
        for (final scope in {
          ..._backupAccounts.keys,
          ..._autoBackupAccounts.keys,
        })
          scope: {
            'autoBackup': _autoBackupAccounts[scope] ?? false,
            'entries': (_backupAccounts[scope] ?? {}).values
                .map((e) => e.toJson())
                .toList(),
          },
      },
    });
    final action = _backupStateWrites.catchError((Object _) {}).then((_) async {
      final temporary = File('$directory/backup-state.next.json');
      final target = File('$directory/backup-state.json');
      await temporary.writeAsString(snapshot, flush: true);
      if (await target.exists()) await target.delete();
      await temporary.rename(target.path);
    });
    _backupStateWrites = action;
    return action;
  }

  String backupLabel(HikeRecord route) {
    if (route.isActive) return '记录中 · 结束后可备份';
    final entry = backupEntries[route.id];
    if (entry == null) {
      return recordStatuses.containsKey(route.id) ? '电脑已有备份 · 可更新' : '尚未备份';
    }
    if (entry.status == 'uploading') return '正在备份';
    if (entry.status == 'queued') return '等待备份';
    if (entry.status == 'failed') return '备份失败 · 可重试';
    return entry.savedFingerprint ==
            backupFingerprint(route, stopsFor(route.id))
        ? '已备份'
        : '有更新 · 待备份';
  }

  bool needsRouteBackup(HikeRecord route) =>
      !route.isDemo && (route.isActive || backupLabel(route) != '已备份');
  bool get needsMomentsBackup =>
      standaloneMoments.isNotEmpty && momentsBackupLabel != '已备份';
  Future<void> acknowledgeBackup(
    HikeRecord route,
    List<CheckIn> stops,
    ComputerService connection,
  ) async {
    final scope = _backupScope;
    if (scope == null || !identical(computer, connection)) return;
    final current = routeById(route.id);
    if (current == null ||
        backupFingerprint(current, stopsFor(route.id)) !=
            backupFingerprint(route, stops)) {
      return;
    }
    _backupAccounts.putIfAbsent(scope, () => {})[route.id] = BackupEntry(
      routeId: route.id,
      status: 'saved',
      savedFingerprint: backupFingerprint(route, stops),
      updatedAt: DateTime.now(),
    );
    await _saveBackupState();
    notifyListeners();
  }

  Future<void> acknowledgeMomentsBackup(
    OwnedRecord record,
    List<CheckIn> stops,
    ComputerService connection,
  ) async {
    final scope = _backupScope;
    if (scope == null ||
        !identical(computer, connection) ||
        momentsFingerprint(stops) != momentsFingerprint(standaloneMoments)) {
      return;
    }
    _momentsBackupId = record.localId;
    _backupAccounts.putIfAbsent(
      scope,
      () => {},
    )[_momentsBackupId] = BackupEntry(
      routeId: _momentsBackupId,
      status: 'saved',
      savedFingerprint: momentsFingerprint(stops),
      updatedAt: DateTime.now(),
    );
    await _saveBackupState();
    notifyListeners();
  }

  String get momentsBackupLabel {
    final entry = backupEntries[_momentsBackupId];
    if (entry == null) return '尚未备份';
    if (entry.status == 'queued') return '等待备份';
    if (entry.status == 'uploading') return '正在备份';
    if (entry.status == 'failed') return '备份失败 · 可重试';
    return entry.savedFingerprint == momentsFingerprint(standaloneMoments)
        ? '已备份'
        : '有更新 · 待备份';
  }

  Future<void> setAutoBackup(bool enabled) async {
    final scope = _backupScope;
    if (scope == null) throw StateError('请先连接电脑／NAS。');
    await _loadBackupState();
    _autoBackupAccounts[scope] = enabled;
    await _saveBackupState();
    notifyListeners();
    if (enabled) {
      for (final route in hikes.where((r) => !r.isDemo && !r.isActive)) {
        await _queueBackup(route.id);
      }
      if (standaloneMoments.isNotEmpty) await _queueBackup(_momentsBackupId);
      unawaited(retryBackups());
    }
  }

  Future<void> recordEdited(String? routeId) async {
    if (_disposed) return;
    notifyListeners();
    if (!autoBackup) return;
    if (routeId == null) {
      await _queueBackup(_momentsBackupId);
      unawaited(retryBackups());
      return;
    }
    final route = routeById(routeId);
    if (route == null || route.isActive || route.isDemo) return;
    await _queueBackup(routeId);
    unawaited(retryBackups());
  }

  Future<void> _queueBackup(String id) async {
    final scope = _backupScope;
    if (scope == null) throw StateError('请先连接电脑／NAS。');
    final route = routeById(id), moments = id == _momentsBackupId;
    if (route == null && !moments) throw StateError('找不到这条徒步记录。');
    if (route?.isActive == true) throw StateError('请结束徒步后再备份。');
    await _loadBackupState();
    final entries = _backupAccounts.putIfAbsent(scope, () => {});
    final old = entries[id];
    if (old?.status == 'uploading') return;
    entries[id] = BackupEntry(
      routeId: id,
      status: 'queued',
      savedFingerprint: old?.savedFingerprint,
      updatedAt: old?.updatedAt,
      attempts: old?.attempts ?? 0,
    );
    await _saveBackupState();
    if (!_disposed) notifyListeners();
  }

  Future<void> backupRoute(String id, {bool retry = false}) {
    if (accountSyncing) return Future.error(StateError('正在自动同步账号，请同步完成后再备份。'));
    final connection = computer, scope = _backupScope;
    if (connection == null || scope == null) {
      return Future.error(StateError('请先连接电脑／NAS。'));
    }
    final key = '$scope\n$id';
    final pending = _backupInFlight[key];
    if (pending != null) return pending;
    late Future<void> task;
    task =
        (() async {
          await _queueBackup(id);
          final upload = _backupTransfers
              .catchError((Object _) {})
              .then((_) => _uploadBackup(connection, scope, id));
          _backupTransfers = upload.catchError((Object _) {});
          await upload;
        })().whenComplete(() {
          if (identical(_backupInFlight[key], task)) {
            _backupInFlight.remove(key);
          }
        });
    _backupInFlight[key] = task;
    return task;
  }

  Future<void> backupStandaloneMoments() => backupRoute(_momentsBackupId);

  Future<void> _uploadBackup(
    ComputerService connection,
    String scope,
    String id,
  ) async {
    if (_disposed || !identical(connection, computer)) {
      throw StateError('连接已改变，备份保留在原账号队列。');
    }
    final route = routeById(id), moments = id == _momentsBackupId;
    if (route == null && !moments) return;
    if (route?.isActive == true) throw StateError('请结束徒步后再备份。');
    final entries = _backupAccounts.putIfAbsent(scope, () => {}),
        old = entries[id];
    final stops = moments ? standaloneMoments : stopsFor(id);
    final fingerprint = moments
        ? momentsFingerprint(stops)
        : backupFingerprint(route!, stops);
    transferRouteId = id;
    transferMessage = '正在备份 ${moments ? '独立打卡' : route!.title}';
    transferProgress = 0;
    entries[id] = BackupEntry(
      routeId: id,
      status: 'uploading',
      savedFingerprint: old?.savedFingerprint,
      updatedAt: old?.updatedAt,
    );
    final previousProgress = connection.backupProgress;
    connection.backupProgress = (done, total) {
      if (!_disposed && identical(connection, computer)) {
        transferProgress = total == 0 ? 0 : done / total;
        notifyListeners();
      }
    };
    try {
      await _saveBackupState();
      if (!_disposed) notifyListeners();
      if (moments) {
        await connection.backupMoments(id, stops);
      } else {
        await connection.backup(route!, stops);
      }
      entries[id] = BackupEntry(
        routeId: id,
        status: 'saved',
        savedFingerprint: fingerprint,
        updatedAt: DateTime.now(),
      );
      await _saveBackupState();
      if (!_disposed && identical(connection, computer)) {
        await loadRecordStatuses(force: true);
      }
    } catch (error) {
      final attempts = (old?.attempts ?? 0) + 1;
      final waitMinutes = (1 << attempts.clamp(0, 4)).clamp(1, 30).toInt();
      entries[id] = BackupEntry(
        routeId: id,
        status: 'failed',
        savedFingerprint: old?.savedFingerprint,
        updatedAt: old?.updatedAt,
        error: error.toString().replaceFirst(
          RegExp(r'^(Bad state: |HttpException: |FormatException: )'),
          '',
        ),
        attempts: attempts,
        nextAttemptAt: DateTime.now().add(Duration(minutes: waitMinutes)),
      );
      await _saveBackupState();
      rethrow;
    } finally {
      connection.backupProgress = previousProgress;
      transferRouteId = null;
      transferMessage = null;
      transferProgress = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> retryBackups({bool onlyDue = false}) async {
    if (changingService) return;
    if (_retryingBackups || computer == null || _disposed || accountSyncing) {
      return;
    }
    _retryingBackups = true;
    final connection = computer;
    try {
      final pending = backupEntries.values
          .where(
            (e) =>
                (e.status == 'queued' || e.status == 'failed') &&
                (!onlyDue ||
                    e.nextAttemptAt == null ||
                    !e.nextAttemptAt!.isAfter(DateTime.now())),
          )
          .toList();
      for (final entry in pending) {
        if (_disposed || !identical(connection, computer)) break;
        final route = routeById(entry.routeId);
        if ((route == null && entry.routeId != _momentsBackupId) ||
            route?.isActive == true) {
          continue;
        }
        try {
          await backupRoute(entry.routeId, retry: true);
        } catch (_) {
          break;
        }
      }
    } finally {
      _retryingBackups = false;
    }
  }

  Future<void> cancelBackupRetry(String id) async {
    final scope = _backupScope;
    if (scope == null || backupEntries[id]?.status == 'uploading') return;
    _backupAccounts[scope]?.remove(id);
    await _saveBackupState();
    notifyListeners();
  }

  Future<bool> restoreComputerRecord(
    String recordId, {
    bool replaceExisting = false,
  }) async {
    final connection = computer, root = repository.directoryPath;
    if (connection == null || root == null) throw StateError('请先连接电脑／NAS。');
    if (transferring) throw StateError('请等待当前传输完成。');
    final stage = Directory(
      '$root/photos/restore-${DateTime.now().microsecondsSinceEpoch}',
    );
    transferRouteId = 'restore:$recordId';
    transferMessage = '正在恢复记录与原图';
    transferProgress = 0;
    notifyListeners();
    var keepFiles = false;
    try {
      final record = await connection.restoreRecord(
        recordId,
        stage,
        onProgress: (done, total) {
          if (!_disposed) {
            transferProgress = total == 0 ? 1 : done / total;
            notifyListeners();
          }
        },
      );
      if (_disposed || !identical(connection, computer)) {
        throw StateError('连接已改变，本次恢复已取消。');
      }
      final route = record.route;
      final result = record.recordKind == 'moments'
          ? await repository.restoreMoments(
              record.stops,
              replaceExisting: replaceExisting,
            )
          : await repository.restoreHike(
              route!,
              record.stops,
              replaceExisting: replaceExisting,
            );
      if (result) {
        keepFiles = true;
        final scope = _backupScope!;
        if (route != null) {
          _backupAccounts.putIfAbsent(scope, () => {})[route.id] = BackupEntry(
            routeId: route.id,
            status: 'saved',
            savedFingerprint: backupFingerprint(
              routeById(route.id)!,
              stopsFor(route.id),
            ),
            updatedAt: DateTime.now(),
          );
        }
        await _saveBackupState();
      }
      return result;
    } finally {
      if (!keepFiles && await stage.exists()) {
        await stage.delete(recursive: true);
      }
      transferRouteId = null;
      transferMessage = null;
      transferProgress = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> loadRecordStatuses({bool force = false}) async {
    final connection = computer;
    if (connection == null || _disposed) return;
    if (identical(_recordStatusConnection, connection) &&
        _recordStatusPending != null) {
      await _recordStatusPending;
      if (force && identical(connection, computer) && !_disposed) {
        await loadRecordStatuses();
      }
      return;
    }
    final done = Completer<void>();
    _recordStatusConnection = connection;
    _recordStatusPending = done.future;
    loadingRecordStatuses = true;
    recordStatusError = null;
    notifyListeners();
    try {
      final statuses = await connection.recordStatuses();
      if (!_disposed && identical(connection, computer)) {
        recordStatuses = {
          for (final status in statuses) status.localId: status,
        };
        recordStatusesLoaded = true;
      }
    } catch (error) {
      if (!_disposed && identical(connection, computer)) {
        recordStatusError = error.toString();
      }
    } finally {
      done.complete();
      if (identical(_recordStatusPending, done.future)) {
        _recordStatusPending = null;
        _recordStatusConnection = null;
      }
      if (!_disposed && identical(connection, computer)) {
        loadingRecordStatuses = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadDiscoveries({bool force = false}) async {
    final connection = computer;
    if (connection == null) return;
    if (loadingDiscoveries) {
      await _discoverDone?.future;
      if (force) await loadDiscoveries();
      return;
    }
    final done = Completer<void>();
    _discoverDone = done;
    loadingDiscoveries = true;
    discoverError = null;
    notifyListeners();
    try {
      final root = repository.directoryPath;
      if (root == null) throw StateError('本地存储尚未准备好。');
      final result = await connection.discoveries(
        Directory('$root/discovery-photos'),
      );
      if (identical(connection, computer)) {
        discoveries = result;
        await DesktopWidgetBridge.update(connection, result);
        if (signedIn && !accountSyncing) unawaited(synchronizeFavorites());
      }
    } catch (error) {
      discoverError = error.toString();
    } finally {
      loadingDiscoveries = false;
      done.complete();
      if (identical(_discoverDone, done)) _discoverDone = null;
      notifyListeners();
    }
  }

  Future<void> withdrawDiscovery(String id) async {
    final connection = computer;
    if (connection == null) throw StateError('请先连接电脑。');
    await connection.request('/discover/$id', method: 'DELETE');
    discoveries.removeWhere((d) => d.id == id);
    notifyListeners();
    await loadRecordStatuses(force: true);
  }

  @override
  void dispose() {
    _syncNotice?.cancel();
    galleryPreferences.dispose();
    _disposed = true;
    _poll?.cancel();
    _backupRetry?.cancel();
    super.dispose();
  }
}
