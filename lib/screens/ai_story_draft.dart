import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../models.dart';

class AiStoryDraft extends StatefulWidget {
  const AiStoryDraft({
    super.key,
    required this.controller,
    required this.stops,
  });
  final AppController controller;
  final List<CheckIn> stops;
  @override
  State<AiStoryDraft> createState() => _AiStoryDraftState();
}

class _AiStoryDraftState extends State<AiStoryDraft> {
  final _selected = <String>{};
  final _title = TextEditingController(),
      _description = TextEditingController();
  bool _busy = false, _draft = false;
  String? _error;
  bool? _configured;
  @override
  void initState() {
    super.initState();
    _loadConfiguration();
  }

  Future<void> _loadConfiguration() async {
    final connection = widget.controller.computer;
    if (connection == null) {
      setState(() {
        _configured = false;
        _error = '请先在“我的”连接电脑／NAS，AI 由自己的服务转发。';
      });
      return;
    }
    setState(() {
      _configured = null;
      _error = null;
    });
    try {
      final result = await connection.request('/ai/config');
      if (mounted) setState(() => _configured = result['configured'] == true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _configured = false;
          _error = 'AI 服务暂时无法连接，请检查 NAS 服务是否已更新。';
        });
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final connection = widget.controller.computer;
    if (connection == null) {
      setState(() => _error = '请先在“我的”连接电脑／NAS，AI 由自己的服务转发。');
      return;
    }
    final stops = widget.stops.where((s) => _selected.contains(s.id)).toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('将这些文字发送给 DeepSeek？'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '仅发送下面列出的文字，不附带照片和定位字段。DeepSeek 可能产生 API 费用；草稿先预览，保存和发布都由你确认。',
                ),
                const SizedBox(height: 12),
                for (final s in stops)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SelectableText('${s.title}\n${s.note}'),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认发送并生成'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await connection.request(
        '/ai/draft',
        method: 'POST',
        json: {
          'confirmed': true,
          'stops': stops
              .map((s) => {'title': s.title, 'note': s.note})
              .toList(),
        },
      );
      if (mounted) {
        setState(() {
          _title.text = result['title'] as String;
          _description.text = result['description'] as String;
          _draft = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('AI 整理路线手记')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            '从你留下的文字，整理一次自己的旅程。',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          const Text(
            '只勾选愿意发送给 DeepSeek 的打卡，最多 30 条、共 16000 字。手记中的住址或其他私人信息请先自行检查。',
            style: TextStyle(fontSize: 12, height: 1.7),
          ),
          const SizedBox(height: 14),
          if (!_draft) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '已选 ${_selected.length} / ${widget.stops.length}',
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : () => setState(_selected.clear),
                  child: const Text('清空'),
                ),
              ],
            ),
            if (widget.stops.isEmpty) const Text('还没有可整理的打卡。先写下一些沿途文字吧。'),
            for (final s in widget.stops)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _selected.contains(s.id),
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        if (v == true && _selected.length < 30) {
                          _selected.add(s.id);
                        } else {
                          _selected.remove(s.id);
                        }
                      }),
                title: Text(s.title),
                subtitle: Text(
                  s.note,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ] else ...[
            const Text(
              'AI 草稿 · 尚未保存',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              maxLength: 60,
              decoration: const InputDecoration(labelText: '标题'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              minLines: 6,
              maxLines: 14,
              maxLength: 500,
              decoration: const InputDecoration(labelText: '游记草稿'),
            ),
            const Text(
              '核对事实后使用。会先填回编辑页，点击编辑页的“保存”才写入本机；已有发现副本保持原样。',
              style: TextStyle(fontSize: 12, height: 1.6),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_configured == null) const LinearProgressIndicator(),
          if (_configured == false) ...[
            const Text(
              'AI 尚未启用。请管理员在 NAS 配置 DeepSeek API Key；本机记录和其他功能可照常使用。',
              style: TextStyle(fontSize: 12, height: 1.6),
            ),
            TextButton(
              onPressed: _loadConfiguration,
              child: const Text('重新检查 AI 配置'),
            ),
          ],
          const SizedBox(height: 18),
          if (!_draft)
            FilledButton.icon(
              onPressed: _busy || _selected.isEmpty || _configured != true
                  ? null
                  : _generate,
              icon: const Icon(Icons.auto_awesome_outlined),
              label: Text(_busy ? '正在整理，请稍候…' : '预览所选文字并生成'),
            ),
          if (_draft)
            FilledButton(
              onPressed: () {
                if (_title.text.trim().isEmpty ||
                    _title.text.runes.length > 60 ||
                    _description.text.trim().isEmpty ||
                    _description.text.runes.length > 500) {
                  setState(() => _error = '请填写 1–60 字标题与 1–500 字草稿。');
                  return;
                }
                Navigator.pop(context, {
                  'title': _title.text.trim(),
                  'description': _description.text.trim(),
                });
              },
              child: const Text('使用草稿，返回编辑页'),
            ),
        ],
      ),
    ),
  );
}
