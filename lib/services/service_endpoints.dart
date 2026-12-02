part of '../app_controller.dart';

class ServerEndpoint {
  const ServerEndpoint(this.address, this.label, {this.instanceId = ''});
  final String address, label, instanceId;
  Map<String, String> toJson() => {
    'address': address,
    'label': label,
    'instanceId': instanceId,
  };
}

extension ServiceEndpoints on AppController {
  Future<void> refreshServiceEntrances() async {
    final connection = computer;
    if (!signedIn || connection == null || changingService) return;
    try {
      final identity = await connection.request('/me');
      if (!identical(connection, computer) || !signedIn || identity is! Map) {
        return;
      }
      if (identity['instanceId'] is! String || identity['accountId'] is! String) {
        return;
      }
      if (connection.instanceId.isNotEmpty &&
          connection.instanceId != identity['instanceId']) {
        return;
      }
      if (connection.accountId.isNotEmpty &&
          connection.accountId != identity['accountId']) {
        return;
      }
      connection.instanceId = identity['instanceId'] as String;
      connection.accountId = identity['accountId'] as String;
      for (final address
          in (identity['serviceAddresses'] as List? ?? [])
              .whereType<String>()
              .take(4)) {
        if (ignoredServiceEndpoints.contains(address)) continue;
        if (!identical(connection, computer) || !signedIn) return;
        try {
          await _rememberEndpoint(
            ComputerService.validateAddress(address),
            instanceId: connection.instanceId,
          );
        } on FormatException {
          /* Ignore an outdated/malformed advertised alias. */
        }
      }
      if (!identical(connection, computer) || !signedIn) return;
      await _rememberEndpoint(
        connection.baseUrl,
        instanceId: connection.instanceId,
      );
      await _saveSessionState();
      refresh();
    } catch (_) {
      /* An unreachable old tunnel must never trigger logout. */
    }
  }

  Future<void> saveServiceAddressPreference(String address) async {
    if (signedIn) throw StateError('已登录时请使用地址切换。');
    final validated = ComputerService.validateAddress(address);
    ignoredServiceEndpoints.remove(validated);
    await _rememberEndpoint(validated);
    refresh();
  }

  Future<void> _loadDeviceSettings() async {
    final file = File('${repository.directoryPath}/device-settings.json');
    if (!await file.exists()) return;
    try {
      final value = jsonDecode(await file.readAsString()) as Map;
      for (final row in value['endpoints'] as List? ?? []) {
        final address = ComputerService.validateAddress(
          row['address'] as String,
        );
        if ((value['ignored'] as List? ?? []).whereType<String>().contains(address)) {
          ignoredServiceEndpoints.add(address);
          continue;
        }
        if (!serviceEndpoints.any((e) => e.address == address)) {
          serviceEndpoints.add(
            ServerEndpoint(
              address,
              row['label'] as String? ?? '服务器',
              instanceId: row['instanceId'] as String? ?? '',
            ),
          );
        }
      }
      savedServiceAddress = value['selected'] as String? ?? '';
      ignoredServiceEndpoints
        ..clear()
        ..addAll((value['ignored'] as List? ?? []).whereType<String>());
      if (!serviceEndpoints.any((e) => e.address == savedServiceAddress)) {
        savedServiceAddress = serviceEndpoints.firstOrNull?.address ?? '';
      }
    } catch (_) {
      /* A damaged address preference never deletes account data. */
    }
  }

  Future<void> _rememberEndpoint(
    String address, {
    String? label,
    String instanceId = '',
  }) {
    final existing = serviceEndpoints
        .where((e) => e.address == address)
        .firstOrNull;
    final display = label?.trim();
    final endpoint = ServerEndpoint(
      address,
      display?.isNotEmpty == true
          ? display!
          : existing?.label ??
                (Uri.parse(address).scheme == 'http' ? '局域网' : '外网'),
      instanceId: instanceId.isNotEmpty
          ? instanceId
          : existing?.instanceId ?? '',
    );
    serviceEndpoints = [
      ...serviceEndpoints.where((e) => e.address != address),
      endpoint,
    ];
    savedServiceAddress = address;
    final snapshot = jsonEncode({
      'selected': address,
      'endpoints': serviceEndpoints.map((e) => e.toJson()).toList(),
      'ignored': ignoredServiceEndpoints.toList(),
    });
    final action = _deviceSettingsWrites.catchError((Object _) {}).then((
      _,
    ) async {
      final file = File('${repository.directoryPath}/device-settings.json');
      await file.writeAsString(snapshot, flush: true);
    });
    _deviceSettingsWrites = action;
    return action;
  }

  Future<void> forgetServiceAddress(String address) async {
    if (computer?.baseUrl == address) throw StateError('正在使用的地址不能移除。');
    serviceEndpoints.removeWhere((e) => e.address == address);
    ignoredServiceEndpoints.add(address);
    if (savedServiceAddress == address) {
      savedServiceAddress =
          computer?.baseUrl ?? serviceEndpoints.firstOrNull?.address ?? '';
    }
    await _deviceSettingsWrites;
    await File(
      '${repository.directoryPath}/device-settings.json',
    ).writeAsString(
      jsonEncode({
        'selected': savedServiceAddress,
        'endpoints': serviceEndpoints.map((e) => e.toJson()).toList(),
        'ignored': ignoredServiceEndpoints.toList(),
      }),
      flush: true,
    );
    refresh();
  }

  Future<void> _checkServerIdentity(
    ComputerService previous,
    String address,
  ) async {
    if (previous.instanceId.isEmpty) {
      return; // Legacy sessions are proven with their existing token below.
    }
    final probe = ComputerService(baseUrl: address, token: '', name: '');
    try {
      final status = await probe.request('/status');
      if (status is! Map || status['instanceId'] != previous.instanceId) {
        throw StateError('这个地址属于另一台服务器，不能与当前记录混用。原账号和本机内容已保留。');
      }
    } finally {
      await probe.close();
    }
  }

  Future<void> changeServiceAddress(String address, {String? label}) async {
    requireLogin();
    if (changingService || transferring || _localTransfers.isNotEmpty) {
      throw StateError('请等待当前传输或本机保存完成后再切换。');
    }
    final previous = computer!, base = ComputerService.validateAddress(address);
    ignoredServiceEndpoints.remove(base);
    if (base == previous.baseUrl) {
      await _rememberEndpoint(
        base,
        label: label,
        instanceId: previous.instanceId,
      );
      refresh();
      return;
    }
    changingService = true;
    refresh();
    ComputerService? next;
    try {
      await _checkServerIdentity(previous, base);
      next = ComputerService(
        baseUrl: base,
        token: previous.token,
        name: previous.name,
        instanceId: previous.instanceId,
        accountId: previous.accountId,
      );
      try {
        await next.ownedRecords();
      } on ServiceResponseException catch (error) {
        if (error.statusCode == 401) rethrow;
        throw StateError('地址未验证成功，本机内容已保留，请检查 NAS 和网络。');
      } catch (_) {
        throw StateError('地址未验证成功，本机内容已保留，请检查 NAS 和网络。');
      }
      // A legacy installation can learn its server identity after token proof.
      if (previous.instanceId.isEmpty) {
        try {
          final identity = await next.request('/me');
          if (identity is Map &&
              identity['instanceId'] is String &&
              identity['accountId'] is String) {
            await next.close();
            next = ComputerService(
              baseUrl: base,
              token: previous.token,
              name: previous.name,
              instanceId: identity['instanceId'] as String,
              accountId: identity['accountId'] as String,
            );
          }
        } catch (_) {
          /* Older servers keep token-based address verification. */
        }
      }
      await _replaceService(previous, next!, label: label);
      next = null;
    } finally {
      await next?.close();
      changingService = false;
      refresh();
    }
  }

  Future<void> renewServiceLogin(
    String address,
    String password, {
    String? label,
  }) async {
    requireLogin();
    if (changingService || transferring || _localTransfers.isNotEmpty) {
      throw StateError('请等待当前传输或保存完成后再验证。');
    }
    final previous = computer!, base = ComputerService.validateAddress(address);
    changingService = true;
    refresh();
    ComputerService? next;
    try {
      await _checkServerIdentity(previous, base);
      next = await ComputerService.signIn(
        address: base,
        name: previous.name,
        password: password,
        previousToken: previous.token,
      );
      final sameIdentity =
          previous.instanceId.isNotEmpty &&
          previous.accountId.isNotEmpty &&
          next.instanceId == previous.instanceId &&
          next.accountId == previous.accountId;
      if (!sameIdentity && !next.previousSessionMatched) {
        throw StateError('无法确认这是原服务器上的同一账号，已保留全部本机记录。请核对服务器；不要退出账号。');
      }
      await _replaceService(previous, next, label: label);
      next = null;
    } finally {
      await next?.close();
      changingService = false;
      refresh();
    }
  }

  Future<void> _replaceService(
    ComputerService previous,
    ComputerService next, {
    String? label,
  }) async {
    if (!identical(previous, computer) || loggingOut) {
      throw StateError('账号状态已变化，请重试。');
    }
    await previous.close();
    await _favoriteSyncTask;
    await _accountSyncTask;
    final oldScope = _backupScope!, newScope = '${next.baseUrl}\n${next.name}';
    if (_backupAccounts.containsKey(oldScope)) {
      _backupAccounts[newScope] = {..._backupAccounts[oldScope]!};
    }
    if (_autoBackupAccounts.containsKey(oldScope)) {
      _autoBackupAccounts[newScope] = _autoBackupAccounts[oldScope]!;
    }
    final favorites = Map<String, dynamic>.from(repository.favoriteSync);
    if (favorites['scope'] == oldScope) {
      favorites['scope'] = newScope;
      await repository.saveFavoriteState(repository.favorites, favorites);
    }
    await setComputer(next, synchronize: false);
    await _rememberEndpoint(
      next.baseUrl,
      label: label,
      instanceId: next.instanceId,
    );
    _favoriteLoadedScope = null;
    await _saveBackupState();
    unawaited(synchronizeAccount(restoreMissing: false));
  }
}
