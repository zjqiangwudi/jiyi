part of '../app_controller.dart';

extension AccountSynchronization on AppController {
  void _ensureFavoriteState() {
    final scope = _backupScope;
    if (scope == null || _favoriteLoadedScope == scope) return;
    _favoriteLoadedScope = scope;
    accountFavorites.clear();
    _favoritePending.clear();
    final state = repository.favoriteSync;
    if (state['scope'] == scope) {
      for (final raw in state['items'] as List? ?? []) {
        final item = AccountFavorite.fromJson(
          Map<String, dynamic>.from(raw as Map),
        );
        accountFavorites[item.routeId] = item;
      }
      for (final e in (state['pending'] as Map? ?? {}).entries) {
        _favoritePending[e.key as String] = Map<String, dynamic>.from(
          e.value as Map,
        );
      }
    } else if (state.isEmpty) {
      // Upgrade the old device-only favorites once; never replace server favorites.
      for (final id in repository.favorites) {
        final item = _describeFavorite(id);
        accountFavorites[id] = item;
        _favoritePending[id] = {
          'wanted': true,
          'revision': DateTime.now().microsecondsSinceEpoch,
          'item': item.toJson(),
        };
      }
    }
  }

  AccountFavorite _describeFavorite(
    String id, {
    String? title,
    String? author,
  }) {
    final entry = discoveries.where((e) => e.route.id == id).firstOrNull;
    return accountFavorites[id] ??
        AccountFavorite(
          routeId: id,
          title: title ?? entry?.route.title ?? routeById(id)?.title ?? '收藏的路线',
          author: author ?? entry?.author ?? '',
          kind: id.startsWith('discovery-')
              ? 'discovery'
              : id.startsWith('demo-')
              ? 'demo'
              : 'local',
        );
  }

  Future<void> _persistFavorites() {
    // A metadata refresh should not rewrite the whole photo journal when the
    // favorite list has not changed (especially on every app resume).
    if (accountFavorites.isEmpty &&
        _favoritePending.isEmpty &&
        repository.favoriteSync.isEmpty &&
        repository.favorites.isEmpty) {
      return Future.value();
    }
    final state = <String, dynamic>{
      'scope': _backupScope,
      'items': accountFavorites.values.map((v) => v.toJson()).toList(),
      'pending': {
        for (final e in _favoritePending.entries)
          e.key: Map<String, dynamic>.from(e.value),
      },
    };
    if (jsonEncode(repository.favoriteSync) == jsonEncode(state) &&
        repository.favorites.length == accountFavorites.length &&
        repository.favorites.containsAll(accountFavorites.keys)) {
      return Future.value();
    }
    return repository.saveFavoriteState(accountFavorites.keys.toSet(), state);
  }

  Future<FavoriteChange> changeFavorite(
    String id, {
    String? title,
    String? author,
  }) async {
    requireLogin();
    _ensureFavoriteState();
    if (favoriteBusy.contains(id)) throw StateError('正在保存这条收藏，请稍候。');
    favoriteBusy.add(id);
    final connection = computer, wanted = !accountFavorites.containsKey(id);
    final item = _describeFavorite(id, title: title, author: author);
    final revision =
        '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
    if (wanted) {
      accountFavorites[id] = item;
    } else {
      accountFavorites.remove(id);
    }
    _favoritePending[id] = {
      'wanted': wanted,
      'revision': revision,
      'item': item.toJson(),
    };
    try {
      await _persistFavorites();
      if (!identical(connection, computer)) throw StateError('账号已改变。');
      if (!accountSyncing) accountSyncMessage = null;
      refresh();
      unawaited(synchronizeFavorites());
      return FavoriteChange(wanted);
    } finally {
      favoriteBusy.remove(id);
      if (!_disposed) refresh();
    }
  }

  Future<bool> synchronizeFavorites() {
    final existing = _favoriteSyncTask;
    if (existing != null) return existing;
    if (!signedIn || _disposed) return Future.value(false);
    _ensureFavoriteState();
    final connection = computer!;
    late Future<bool> task;
    task = _syncFavorites(connection).whenComplete(() {
      if (identical(task, _favoriteSyncTask)) _favoriteSyncTask = null;
      if (!_disposed) refresh();
      if (!_disposed &&
          identical(connection, computer) &&
          signedIn &&
          _favoritePending.isNotEmpty &&
          favoriteSyncError == null) {
        unawaited(
          Future<void>.microtask(() async {
            await synchronizeFavorites();
          }),
        );
      }
    });
    _favoriteSyncTask = task;
    return task;
  }

  Future<bool> _syncFavorites(ComputerService connection) async {
    try {
      while (_favoritePending.isNotEmpty) {
        if (_disposed || !identical(connection, computer) || loggingOut) {
          return false;
        }
        final id = _favoritePending.keys.first,
            operation = _favoritePending.values.first;
        final result = await connection.request(
          '/favorites/${Uri.encodeComponent(id)}',
          method: operation['wanted'] == true ? 'PUT' : 'DELETE',
          json: operation['wanted'] == true ? operation['item'] : null,
        );
        if (_disposed || !identical(connection, computer) || loggingOut) {
          return false;
        }
        if (_favoritePending[id]?['revision'] == operation['revision']) {
          if (operation['wanted'] == true &&
              result is Map &&
              result['routeId'] == id) {
            accountFavorites[id] = AccountFavorite.fromJson(
              Map<String, dynamic>.from(result),
            );
          }
          _favoritePending.remove(id);
          await _persistFavorites();
        }
      }
      final rows = await connection.request('/favorites');
      if (_disposed || !identical(connection, computer) || loggingOut) {
        return false;
      }
      if (rows is! List) throw const FormatException('请先更新 NAS 服务以同步收藏。');
      final remote = <String, AccountFavorite>{};
      for (final raw in rows) {
        final item = AccountFavorite.fromJson(
          Map<String, dynamic>.from(raw as Map),
        );
        remote[item.routeId] = item;
      }
      // A new tap during the fetch always wins over this older server response.
      for (final e in _favoritePending.entries) {
        if (e.value['wanted'] == true) {
          remote[e.key] = AccountFavorite.fromJson(
            Map<String, dynamic>.from(e.value['item'] as Map),
          );
        } else {
          remote.remove(e.key);
        }
      }
      accountFavorites
        ..clear()
        ..addAll(remote);
      await _persistFavorites();
      favoriteSyncError = null;
      return true;
    } catch (error) {
      if (identical(connection, computer) && !loggingOut) {
        favoriteSyncError = '收藏暂未同步，请检查 NAS 连接后重试。';
      }
      return false;
    }
  }

  Future<void> _saveSessionState() async {
    if (loggingOut || logoutPending) return;
    await _writeSettings({
      'shareBaseUrl': shareBaseUrl,
      'computer': computer?.toJson(),
      'restorePending': _restorePending,
    });
  }

  Future<void> synchronizeAccount({bool restoreMissing = true}) {
    final existing = _accountSyncTask;
    if (existing != null) return existing;
    if (!signedIn || _disposed) return Future.value();
    final connection = computer!;
    late Future<void> task;
    task = _syncAccount(connection, restoreMissing).whenComplete(() {
      if (identical(task, _accountSyncTask)) _accountSyncTask = null;
    });
    _accountSyncTask = task;
    return task;
  }

  Future<void> _syncAccount(
    ComputerService connection,
    bool restoreMissing,
  ) async {
    accountSyncing = true;
    accountSyncError = null;
    accountSyncMessage = '正在连接 NAS，同步账号数据…';
    _syncNotice?.cancel();
    syncCompleted = 0;
    syncTotal = 0;
    _syncRestoring = false;
    refresh();
    var restored = 0, failed = 0;
    final errors = <String>[];
    try {
      if (restoreMissing) _restorePending = true;
      await _saveSessionState();
      final records = restoreMissing
          ? await connection.ownedRecords()
          : <OwnedRecord>[];
      if (_disposed || !identical(connection, computer)) return;
      accountSyncMessage = '正在同步收藏与圈内路线…';
      refresh();
      if (!await synchronizeFavorites()) errors.add('收藏暂未同步');
      if (_disposed || !identical(connection, computer)) return;
      final pending = records
          .where(
            (r) => r.recordKind == 'moments'
                ? r.checkInIds == null ||
                      !standaloneMoments
                          .map((s) => s.id)
                          .toSet()
                          .containsAll(r.checkInIds!)
                : routeById(r.localId) == null,
          )
          .toList();
      syncTotal = pending.length;
      _syncRestoring = true;
      for (final record in pending) {
        if (_disposed || !identical(connection, computer)) return;
        accountSyncMessage =
            '正在恢复 ${syncCompleted + 1}/$syncTotal · ${record.title}';
        refresh();
        try {
          if (await restoreComputerRecord(record.id)) restored++;
        } catch (_) {
          failed++;
        }
        syncCompleted++;
        refresh();
      }
      if (_disposed || !identical(connection, computer)) return;
      _restorePending = failed > 0;
      if (failed > 0) errors.add('$failed 项备份恢复未完成');
      for (final record in records.where((r) => r.recordKind == 'moments')) {
        final stops = standaloneMoments;
        if (record.checkInIds != null &&
            record.checkInIds!.length == stops.length &&
            record.checkInIds!.toSet().containsAll(stops.map((s) => s.id))) {
          try {
            if (await connection.matchesMomentsBackup(record, stops)) {
              await acknowledgeMomentsBackup(record, stops, connection);
              break;
            }
          } on Object {
            /* Content is kept; verification can be retried in backup management. */
          }
        }
      }
      accountSyncMessage = '正在刷新圈内路线…';
      _syncRestoring = false;
      refresh();
      await loadDiscoveries(force: true);
      if (_disposed || !identical(connection, computer)) return;
      if (discoverError != null) errors.add('圈内路线暂未刷新');
      await _saveSessionState();
      await loadRecordStatuses(force: true);
      accountSyncMessage = errors.isEmpty
          ? '同步完成 · 恢复 $restored 项记录 · ${accountFavorites.length} 条收藏'
          : '同步未全部完成 · 已恢复 $restored 项记录';
      accountSyncError = errors.isEmpty ? null : errors.join('，');
    } catch (error) {
      if (identical(connection, computer)) {
        accountSyncError =
            error is ServiceResponseException && error.statusCode == 401
            ? '登录凭据已过期，本机内容保留。到「连接我的电脑」重新验证当前账号，无需退出。'
            : '暂时连接不上 NAS，本机内容保留。可在「连接我的电脑」切换内外网入口，无需退出。';
        accountSyncMessage = '同步尚未完成';
      }
    } finally {
      if (identical(connection, computer) && !_disposed) {
        accountSyncing = false;
        _syncRestoring = false;
        refresh();
        if (accountSyncError == null) {
          _syncNotice = Timer(const Duration(seconds: 6), () {
            if (!_disposed) {
              accountSyncMessage = null;
              refresh();
            }
          });
        }
        unawaited(retryBackups(onlyDue: true));
      }
    }
  }
}
