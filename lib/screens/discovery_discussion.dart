import '../services/formatting.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../services/discover_entry.dart';
import '../widgets/story_gallery.dart';
import 'route_detail.dart';

class DiscoveryDiscussion extends StatefulWidget {
  const DiscoveryDiscussion({
    super.key,
    required this.controller,
    required this.discoveryId,
    this.initialCommentId,
  });
  final AppController controller;
  final String discoveryId;
  final String? initialCommentId;
  @override
  State<DiscoveryDiscussion> createState() => _DiscoveryDiscussionState();
}

class _DiscoveryDiscussionState extends State<DiscoveryDiscussion> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  Map<String, dynamic>? _data, _reply;
  final List<Map<String, dynamic>> _comments = [];
  DiscoverEntry? _entry;
  bool _busy = false, _loading = false;
  String? _error, _photosKey;
  int _tab = 1;
  String get _base => '/discover/${Uri.encodeComponent(widget.discoveryId)}';
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  String _date(dynamic seconds) {
    final d = DateTime.fromMillisecondsSinceEpoch(
      ((seconds as num) * 1000).round(),
    ).toLocal();
    return '${d.year}/${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final connection = widget.controller.computer;
    try {
      if (connection == null) throw StateError('请先连接电脑／NAS 并登录，评论需要联网。');
      final data = Map<String, dynamic>.from(
        await connection.request(
              '$_base/discussion${more ? '?before=${_data?['nextBefore']}' : ''}',
            )
            as Map,
      );
      if (!mounted || !identical(connection, widget.controller.computer)) {
        return;
      }
      Map<String, dynamic>? raw;
      if (data['discovery'] is Map) {
        raw = Map<String, dynamic>.from(data['discovery'] as Map);
        final known =
            _entry ??
            widget.controller.discoveries
                .where((e) => e.id == widget.discoveryId)
                .firstOrNull;
        final photos = <String, String>{};
        if (known != null) {
          for (final stop in known.stops) {
            final id = known.photoIds[stop.id];
            if (id != null && stop.photoPath != null) {
              photos[id] = stop.photoPath!;
            }
          }
        }
        _entry = DiscoverEntry.fromJson(raw, photos);
      }
      setState(() {
        _data = data;
        if (!more) _comments.clear();
        _comments.addAll(
          (data['comments'] as List).map(
            (r) => Map<String, dynamic>.from(r as Map),
          ),
        );
      });
      if (raw != null) _loadPhotos(raw);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadPhotos(Map<String, dynamic> raw) async {
    final key = '${raw['id']}:${raw['revision']}', c = widget.controller;
    final connection = c.computer, root = c.repository.directoryPath;
    if (_photosKey == key || connection == null || root == null) return;
    _photosKey = key;
    try {
      final entry = await connection.discussionSnapshot(
        raw,
        Directory('$root/discovery-photos'),
      );
      if (mounted && identical(connection, c.computer) && _photosKey == key) {
        setState(() => _entry = entry);
      }
    } catch (_) {
      if (_photosKey == key) _photosKey = null;
    }
  }

  Future<String?> _original(String stopId) async {
    final id = _entry?.photoIds[stopId],
        root = widget.controller.repository.directoryPath;
    if (id == null || root == null) return null;
    return widget.controller.computer?.originalPhoto(
      id,
      Directory('$root/discovery-photos'),
    );
  }

  Future<void> _send() async {
    if (_text.text.trim().isEmpty || widget.controller.computer == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.computer!.request(
        '$_base/comments',
        method: 'POST',
        json: {
          'body': _text.text.trim(),
          if (_reply != null) 'parentId': _reply!['id'],
        },
      );
      _text.clear();
      if (mounted) setState(() => _reply = null);
      await _load();
      await widget.controller.loadDiscoveries(force: true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条评论？'),
        content: const Text('删除后无法恢复。别人的回复会保留，引用处显示“原评论已删除”。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.controller.computer!.request(
        '$_base/comments/${row['id']}',
        method: 'DELETE',
      );
      await _load();
      await widget.controller.loadDiscoveries(force: true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _routeContext(DiscoverEntry entry) => Container(
    padding: const EdgeInsets.fromLTRB(20, 10, 12, 12),
    color: Theme.of(context).colorScheme.surface,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                entry.route.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => RouteDetail(
                    route: entry.route,
                    controller: widget.controller,
                    externalStops: entry.stops,
                    readOnly: true,
                    author: entry.author,
                    displayDistance: entry.distanceMeters,
                    originalLoader: (s) => _original(s.id),
                  ),
                ),
              ),
              child: const Text('完整路线'),
            ),
          ],
        ),
        Text(
          '${entry.author} · ${(entry.distanceMeters / 1000).toStringAsFixed(2)} km${entry.route.elapsedSeconds > 0 ? ' · ${durationClock(entry.route.elapsedSeconds)}' : ''} · ${entry.stops.length} 个瞬间',
          style: const TextStyle(fontSize: 12, color: Color(0xFF69776D)),
        ),
      ],
    ),
  );
  Widget _comment(Map<String, dynamic> row) => Card(
    color: row['id'] == widget.initialCommentId
        ? const Color(0xFFEAF1E5)
        : null,
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row['author'] as String,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _reply = row;
                        _focus.requestFocus();
                      }),
                child: const Text('回复'),
              ),
              if (row['canDelete'] == true)
                IconButton(
                  tooltip: '删除评论',
                  onPressed: _busy ? null : () => _delete(row),
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
            ],
          ),
          if (row['replyTo'] is Map)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '回复 ${row['replyTo']['author']}：${row['replyTo']['body']}',
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, height: 1.5),
              ),
            ),
          SelectableText(row['body'] as String),
          const SizedBox(height: 8),
          Text(
            _date(row['created']),
            style: const TextStyle(fontSize: 11, color: Color(0xFF69776D)),
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    appBar: AppBar(title: const Text('路线讨论')),
    body: Column(
      children: [
        if (_entry != null) _routeContext(_entry!),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 0, label: Text('路线与照片')),
              ButtonSegment(value: 1, label: Text('评论与回复')),
              ButtonSegment(value: 2, label: Text('更新记录')),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.single),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (_tab == 0 && _entry != null) ...[
                  if (_entry!.route.description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: SelectableText(_entry!.route.description),
                    ),
                  if (_entry!.route.terrain.isNotEmpty)
                    Text('路况：${_entry!.route.terrain}'),
                  if (_entry!.route.supplies.isNotEmpty)
                    Text('补给：${_entry!.route.supplies}'),
                  StoryGallery(
                    stops: _entry!.stops,
                    preferences: widget.controller.galleryPreferences,
                    preferenceKey: 'discussion.stories',
                    originalLoader: (s) => _original(s.id),
                  ),
                ],
                if (_tab == 1 && _data != null) ...[
                  Text(
                    '圈内评论 · ${_data!['total']} 条',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_comments.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('聊聊这条路线，留下对后来者有帮助的经验。'),
                    ),
                  for (final row in [
                    ..._comments.where(
                      (v) => v['id'] == widget.initialCommentId,
                    ),
                    ..._comments.where(
                      (v) => v['id'] != widget.initialCommentId,
                    ),
                  ])
                    _comment(row),
                  if (_data!['nextBefore'] != null)
                    TextButton(
                      onPressed: _loading ? null : () => _load(more: true),
                      child: const Text('加载更早评论'),
                    ),
                ],
                if (_tab == 2 && _data != null) ...[
                  Text(
                    '更新记录 · 第 ${_data!['revision']} 版',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if ((_data!['history'] as List).isEmpty)
                    const Text('此路线发布于旧版，后续更新会从这里开始记录。'),
                  for (final row in _data!['history'] as List)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history),
                      title: Text('第 ${row['revision']} 版 · ${row['note']}'),
                      subtitle: Text(_date(row['created'])),
                    ),
                ],
                if (_data == null && !_loading)
                  TextButton(onPressed: _load, child: const Text('重试')),
              ],
            ),
          ),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_reply != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '回复 ${_reply!['author']}：${_reply!['body']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  IconButton(
                    tooltip: '取消回复',
                    onPressed: _busy
                        ? null
                        : () => setState(() => _reply = null),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: 1000,
                    decoration: InputDecoration(
                      hintText: _reply == null
                          ? '边看路线，边写下你的体验…'
                          : '回复 ${_reply!['author']}…',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed:
                      _busy ||
                          _loading ||
                          _data == null ||
                          widget.controller.computer == null
                      ? null
                      : _send,
                  child: Text(
                    _busy
                        ? '处理中…'
                        : _reply == null
                        ? '发送'
                        : '发送回复',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
