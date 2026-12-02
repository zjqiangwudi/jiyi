import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../services/computer_service.dart';

class PublicationManager extends StatefulWidget {
  const PublicationManager({super.key, required this.controller});
  final AppController controller;
  @override
  State<PublicationManager> createState() => _PublicationManagerState();
}

class _PublicationManagerState extends State<PublicationManager> {
  List<Map<String, dynamic>> _discover = [], _shares = [];
  List<OwnedRecord> _owned = [];
  bool _loading = false, _busy = false;
  String? _error;
  ComputerService? _loadedConnection;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final connection = widget.controller.computer;
    if (connection == null || _loading) return;
    if (!identical(connection, _loadedConnection)) {
      _discover = [];
      _shares = [];
      _owned = [];
    }
    _loadedConnection = connection;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        connection.request('/discover'),
        connection.shares(),
        connection.ownedRecords(),
      ]);
      if (mounted && identical(connection, widget.controller.computer)) {
        setState(() {
          _loadedConnection = connection;
          _discover = (results[0] as List)
              .where((r) => (r as Map)['own'] == true)
              .map((r) => Map<String, dynamic>.from(r as Map))
              .toList();
          _shares = (results[1] as List<Map<String, dynamic>>);
          _owned = results[2] as List<OwnedRecord>;
        });
      }
      await widget.controller.loadRecordStatuses(force: true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirm({
    required String title,
    required String message,
    required Future<void> Function() action,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await action();
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final c = widget.controller;
    final connected = c.computer;
    final sameAccount = identical(connected, _loadedConnection);
    if (connected != null && !sameAccount && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final busy = _loading || _busy;
    return Scaffold(
      appBar: AppBar(
        title: const Text('发布与分享管理'),
        actions: [
          IconButton(
            onPressed: busy ? null : _load,
            icon: const Icon(Icons.refresh),
            tooltip: '刷新发布状态',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              '每个入口，分别掌握',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            const Text(
              '完整备份、发现副本、分享链接独立生效。修改原始名称或照片后，已有副本保持原内容；需要时从路线详情重新发布，或关闭旧链接后生成新链接。',
              style: TextStyle(fontSize: 13, height: 1.7),
            ),
            if (connected == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Text('请先连接电脑／NAS，再查看发布状态。'),
              ),
            if (connected != null) ...[
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    '状态暂未刷新，下面保留上次加载结果。\n$_error',
                    style: const TextStyle(
                      color: Color(0xFF9B523A),
                      fontSize: 12,
                    ),
                  ),
                ),
              const SizedBox(height: 22),
              const Text(
                '完整备份的可见范围',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              for (final record
                  in (sameAccount ? _owned : <OwnedRecord>[]).where(
                    (r) => r.recordKind != 'moments',
                  ))
                Builder(
                  builder: (context) {
                    final status = c.recordStatuses[record.localId];
                    final circle = status?.visibility == 'circle';
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(record.title),
                      subtitle: Text(
                        status == null
                            ? '状态待同步'
                            : circle
                            ? '完整记录 · 圈内可见'
                            : '完整记录 · 仅自己',
                      ),
                      trailing: TextButton(
                        onPressed: busy || status == null
                            ? null
                            : () => _confirm(
                                title: circle ? '改为仅自己？' : '共享完整记录？',
                                message: circle
                                    ? '圈内成员将无法查看完整备份；发现副本和有效分享链接仍需分别撤下或关闭。'
                                    : '圈内成员可以查看整份备份及所有照片。只想分享部分内容时，请从路线详情发布选中的发现副本。',
                                action: () async {
                                  await connected.request(
                                    '/records/${record.id}/visibility',
                                    method: 'POST',
                                    json: {
                                      'visibility': circle
                                          ? 'private'
                                          : 'circle',
                                    },
                                  );
                                },
                              ),
                        child: Text(circle ? '设为仅自己' : '共享完整记录'),
                      ),
                    );
                  },
                ),
              const Divider(height: 34),
              const Text(
                '已发布到发现',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              if (!_loading && _discover.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('没有已发布的发现副本。'),
                ),
              for (final row
                  in sameAccount ? _discover : <Map<String, dynamic>>[])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(row['title'] as String? ?? '路线故事'),
                  subtitle: const Text('圈内成员可查看这份已选内容'),
                  trailing: TextButton(
                    onPressed: busy
                        ? null
                        : () => _confirm(
                            title: '从发现撤下？',
                            message: '这份发现副本、评论和更新记录会被删除，无法恢复。完整备份和分享链接会保留。',
                            action: () =>
                                c.withdrawDiscovery(row['id'] as String),
                          ),
                    child: const Text('撤下'),
                  ),
                ),
              const Divider(height: 34),
              const Text(
                '分享链接',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              if (!_loading && _shares.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('没有分享链接。'),
                ),
              for (final row
                  in sameAccount ? _shares : <Map<String, dynamic>>[])
                _share(row, busy),
            ],
          ],
        ),
      ),
    );
  }

  Widget _share(Map<String, dynamic> row, bool busy) {
    final expires = DateTime.fromMillisecondsSinceEpoch(
      ((row['expires'] as num? ?? 0) * 1000).round(),
    );
    final expired = expires.isBefore(DateTime.now());
    final connection = widget.controller.computer;
    final url = row['url'] as String? ?? '${connection?.baseUrl}${row['path']}';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              row['title'] as String? ?? '路线分享',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              expired
                  ? '已过期'
                  : '${expires.month}月${expires.day}日 ${expires.hour}:${expires.minute.toString().padLeft(2, '0')} 到期',
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            SelectableText(url, style: const TextStyle(fontSize: 12)),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: busy || expired
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: url));
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('链接已复制。')),
                            );
                          }
                        },
                  child: const Text('复制'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _confirm(
                          title: '关闭这个链接？',
                          message: '持有链接的人将无法继续打开。完整备份与发现副本不受影响。',
                          action: () async {
                            await connection!.request(
                              '/shares/${row['id']}',
                              method: 'DELETE',
                            );
                          },
                        ),
                  child: const Text('关闭链接'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
