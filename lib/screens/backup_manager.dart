import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models.dart';
import '../services/computer_service.dart';
import 'backup_preview.dart';
import 'route_detail.dart';

class BackupManager extends StatefulWidget {
  const BackupManager({super.key, required this.controller});
  final AppController controller;
  @override
  State<BackupManager> createState() => _BackupManagerState();
}

class _BackupManagerState extends State<BackupManager> {
  List<OwnedRecord> _records = [];
  bool _loading = false, _batch = false;
  String? _message;
  ComputerService? _recordsConnection;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final connection = widget.controller.computer;
    if (connection == null || _loading) return;
    setState(() => _loading = true);
    try {
      final records = await connection.ownedRecords();
      if (mounted && identical(connection, widget.controller.computer)) {
        setState(() {
          _records = records;
          _recordsConnection = connection;
        });
        for (final record in records.where((r) => r.recordKind == 'route')) {
          final c = widget.controller, route = c.routeById(record.localId);
          if (route == null ||
              route.isActive ||
              !c.needsRouteBackup(route) ||
              c.transferring) {
            continue;
          }
          final stops = c.stopsFor(route.id);
          try {
            if (await connection.matchesBackup(record.id, route, stops)) {
              await c.acknowledgeBackup(route, stops, connection);
            }
          } on Object {
            /* Unknown/offline state remains in the pending list. */
          }
          if (!mounted || !identical(connection, c.computer)) break;
        }
        final c = widget.controller;
        if (mounted &&
            identical(connection, c.computer) &&
            c.needsMomentsBackup &&
            !c.transferring) {
          for (final record in records.where(
            (r) => r.recordKind == 'moments',
          )) {
            final stops = c.standaloneMoments;
            if (record.checkInIds != null &&
                (record.checkInIds!.length != stops.length ||
                    !record.checkInIds!.toSet().containsAll(
                      stops.map((s) => s.id),
                    ))) {
              continue;
            }
            try {
              if (await connection.matchesMomentsBackup(record, stops)) {
                await c.acknowledgeMomentsBackup(record, stops, connection);
                break;
              }
            } on Object {
              /* Keep unknown content visible for an explicit backup. */
            }
            if (!mounted || !identical(connection, c.computer)) break;
          }
        }
      }
    } catch (error) {
      if (mounted) setState(() => _message = _readable(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _readable(Object error) => error.toString().replaceFirst(
    RegExp(r'^(Bad state: |HttpException: |FormatException: )'),
    '',
  );
  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _message = _readable(error));
    }
  }

  Future<void> _toggleAuto(bool value) async {
    if (value) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('开启自动私人备份？'),
          content: const Text(
            '将已结束的徒步和独立打卡保存到当前电脑／NAS。之后结束徒步或修改内容时，App 运行期间会尝试备份，失败保留队列并重试。\n\n使用当前网络，可能消耗移动流量。完整备份按仅自己更新，不会自动发布到发现。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('开启备份'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _run(() => widget.controller.setAutoBackup(value));
  }

  Future<void> _backupAll() async {
    if (_batch) return;
    setState(() => _batch = true);
    try {
      final c = widget.controller;
      for (final route
          in c.hikes
              .where((r) => c.needsRouteBackup(r) && !r.isActive)
              .toList()) {
        await c.backupRoute(route.id);
      }
      if (c.needsMomentsBackup) await c.backupStandaloneMoments();
      if (mounted) setState(() => _message = '已完成私人备份。发现与分享链接保持各自的状态。');
      await _load();
    } catch (error) {
      if (mounted) setState(() => _message = _readable(error));
    } finally {
      if (mounted) setState(() => _batch = false);
    }
  }

  Future<void> _restore(OwnedRecord record) async {
    if (!_isMissing(record)) {
      setState(() => _message = '本机已有这份内容，无需恢复。');
      return;
    }
    final c = widget.controller;
    final existing = record.recordKind == 'moments'
        ? null
        : c.routeById(record.localId);
    var replace = false;
    if (existing != null) {
      if (existing.isActive) {
        setState(() => _message = '正在记录的徒步不能被恢复覆盖。');
        return;
      }
      final selected = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('手机已有这条记录'),
          content: const Text(
            '默认保留本机内容。选择替换后，将使用电脑／NAS 的轨迹、文字和照片覆盖这条本机记录；其他记录不变。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('保留本机'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('用备份替换'),
            ),
          ],
        ),
      );
      if (selected != true) return;
      replace = true;
    } else {
      final selected = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(record.recordKind == 'moments' ? '恢复独立打卡？' : '恢复这条徒步？'),
          content: Text(
            '恢复“${record.title}”的文字、位置与全部照片原图到手机。${record.recordKind == 'moments' ? '同编号打卡默认保留本机版本。' : ''}${record.videoCount > 0 ? '\n附加视频仍保留在 NAS，可在网页查看。' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('恢复到手机'),
            ),
          ],
        ),
      );
      if (selected != true) return;
    }
    await _run(() async {
      final restored = await c.restoreComputerRecord(
        record.id,
        replaceExisting: replace,
      );
      if (mounted) {
        setState(
          () => _message = restored ? '已恢复，可在“我的”查看。' : '本机已有相同内容，已保留本机记录。',
        );
      }
      await _load();
    });
  }

  Future<void> _restoreMissing() async {
    final c = widget.controller;
    final missing = _records.where(_isMissing).toList();
    if (missing.isEmpty) return;
    final chosen = <String>{};
    final selected = await showModalBottomSheet<List<OwnedRecord>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheet).height * .72,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '选择要恢复的备份',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                  ),
                  const Text('先点详情查看，再选择恢复。已有徒步不覆盖，独立打卡保留本机已有版本。'),
                  Row(
                    children: [
                      Expanded(
                        child: Text('已选 ${chosen.length} / ${missing.length}'),
                      ),
                      TextButton(
                        onPressed: () => update(
                          () => chosen.addAll(missing.map((r) => r.id)),
                        ),
                        child: const Text('全选'),
                      ),
                      TextButton(
                        onPressed: () => update(chosen.clear),
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final r in missing)
                          CheckboxListTile(
                            value: chosen.contains(r.id),
                            onChanged: (v) => update(() {
                              if (v == true) {
                                chosen.add(r.id);
                              } else {
                                chosen.remove(r.id);
                              }
                            }),
                            title: Text(r.title),
                            subtitle: Text(
                              '${r.photoCount} 张照片${r.updated == null ? '' : ' · ${r.updated!.toLocal().toString().substring(0, 16)}'}',
                            ),
                            secondary: IconButton(
                              tooltip: '查看备份详情',
                              onPressed: () => _preview(r),
                              icon: const Icon(Icons.visibility_outlined),
                            ),
                          ),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed: chosen.isEmpty
                        ? null
                        : () => Navigator.pop(
                            sheet,
                            missing
                                .where((r) => chosen.contains(r.id))
                                .toList(),
                          ),
                    child: Text('恢复所选 ${chosen.length} 份'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (selected == null || selected.isEmpty || !mounted) return;
    setState(() => _batch = true);
    var count = 0;
    try {
      for (final record in selected) {
        if (await c.restoreComputerRecord(record.id)) count++;
      }
      if (mounted) setState(() => _message = '已恢复 $count 份记录，已有本机版本均保留。');
    } catch (error) {
      if (mounted) {
        setState(() => _message = '已恢复 $count 份，其余可重试。${_readable(error)}');
      }
    } finally {
      if (mounted) setState(() => _batch = false);
    }
    if (mounted) await _load();
  }

  bool _isMissing(OwnedRecord record) {
    final c = widget.controller;
    if (record.recordKind != 'moments') {
      return c.routeById(record.localId) == null;
    }
    final ids = record.checkInIds;
    if (ids == null) return true;
    final local = c.checkIns.map((s) => s.id).toSet();
    return ids.any((id) => !local.contains(id));
  }

  Future<void> _preview(OwnedRecord record) async {
    final connection = widget.controller.computer;
    if (connection == null || !identical(connection, _recordsConnection)) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BackupPreview(
          controller: widget.controller,
          connection: connection,
          record: record,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final c = widget.controller, busy = c.transferring || _batch || _loading;
      final sameAccount = identical(c.computer, _recordsConnection);
      final pending = c.hikes.where(c.needsRouteBackup).toList();
      final missing = sameAccount
          ? _records.where(_isMissing).toList()
          : <OwnedRecord>[];
      return Scaffold(
        appBar: AppBar(
          title: const Text('备份与恢复'),
          actions: [
            IconButton(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
              tooltip: '刷新电脑备份',
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                '把记录留在自己的设备',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                '完整私人备份与公开分享分开。恢复只读取当前账号自己的内容，不会自动开启定位记录。',
                style: TextStyle(fontSize: 13, height: 1.6),
              ),
              if (c.computer == null)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('请先在“连接我的电脑”中登录电脑／NAS。'),
                ),
              if (c.computer != null) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: c.autoBackup,
                  onChanged: busy ? null : _toggleAuto,
                  title: const Text('自动私人备份'),
                  subtitle: const Text('默认关闭；App 运行时尝试，失败保留队列。'),
                ),
                if (c.transferring)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(c.transferMessage ?? '正在传输…'),
                          const SizedBox(height: 10),
                          LinearProgressIndicator(value: c.transferProgress),
                        ],
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed:
                            busy ||
                                (!pending.any((r) => !r.isActive) &&
                                    !c.needsMomentsBackup)
                            ? null
                            : _backupAll,
                        child: const Text('备份待更新内容'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: busy || c.pendingBackupCount == 0
                            ? null
                            : () => _run(() => c.retryBackups()),
                        child: Text('重试队列 ${c.pendingBackupCount}'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text(
                  '待备份或有更新',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
                ),
                if (pending.isEmpty && !c.needsMomentsBackup)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Text('已备份的内容都是最新的。'),
                  ),
                for (final route in pending) _routeTile(route, busy),
                if (c.needsMomentsBackup)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.photo_library_outlined),
                    title: Text('独立打卡 · ${c.standaloneMoments.length} 条'),
                    subtitle: Text(c.momentsBackupLabel),
                    trailing: IconButton(
                      tooltip: '备份独立打卡',
                      onPressed: busy || c.standaloneMoments.isEmpty
                          ? null
                          : () => _run(c.backupStandaloneMoments),
                      icon: const Icon(Icons.backup_outlined),
                    ),
                  ),
                const Divider(height: 34),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '本机缺少，可恢复',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: busy || !sameAccount || missing.isEmpty
                          ? null
                          : _restoreMissing,
                      child: const Text('选择要恢复的记录'),
                    ),
                  ],
                ),
                if (_loading) ...[
                  const LinearProgressIndicator(),
                  const Text(
                    '正在核对 NAS 内容，不上传照片。',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
                if (!_loading && missing.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Text('没有本机缺少的备份，已有内容不会重复显示。'),
                  ),
                for (final record in missing)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      record.recordKind == 'moments'
                          ? Icons.photo_library_outlined
                          : Icons.route_outlined,
                    ),
                    onTap: () => _preview(record),
                    title: Text(record.title),
                    subtitle: Text(
                      '${record.recordKind == 'moments' ? '独立打卡 · ${record.checkInIds == null ? '' : '缺少 ${record.checkInIds!.where((id) => !c.checkIns.any((s) => s.id == id)).length} 条 · '}' : ''}备份含 ${record.photoCount} 张照片${record.videoCount > 0 ? ' · ${record.videoCount} 个视频留在 NAS' : ''}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '查看备份详情',
                          onPressed: () => _preview(record),
                          icon: const Icon(Icons.visibility_outlined),
                        ),
                        TextButton(
                          onPressed: busy ? null : () => _restore(record),
                          child: const Text('恢复'),
                        ),
                      ],
                    ),
                  ),
              ],
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Text(
                    _message!,
                    style: const TextStyle(fontSize: 13, height: 1.7),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _routeTile(HikeRecord route, bool busy) {
    final c = widget.controller, entry = c.backupEntries[route.id];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RouteDetail(route: route, controller: c),
        ),
      ),
      title: Text(route.title),
      subtitle: Text(
        '${c.backupLabel(route)}${entry?.error == null ? '' : '\n${entry!.error}'}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry?.status == 'failed' || entry?.status == 'queued')
            IconButton(
              tooltip: '停止重试',
              onPressed: busy
                  ? null
                  : () => _run(() => c.cancelBackupRetry(route.id)),
              icon: const Icon(Icons.close, size: 18),
            ),
          IconButton(
            tooltip: '备份这条徒步',
            onPressed: busy || route.isActive
                ? null
                : () => _run(() => c.backupRoute(route.id)),
            icon: const Icon(Icons.backup_outlined),
          ),
        ],
      ),
    );
  }
}
