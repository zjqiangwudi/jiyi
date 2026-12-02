import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models.dart';
import '../widgets/memory_map.dart';
import 'ai_story_draft.dart';

class RouteStoryEditor extends StatefulWidget {
  const RouteStoryEditor({
    super.key,
    required this.controller,
    required this.route,
  });
  final AppController controller;
  final HikeRecord route;
  @override
  State<RouteStoryEditor> createState() => _RouteStoryEditorState();
}

class _RouteStoryEditorState extends State<RouteStoryEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.route.title);
  late final _description = TextEditingController(
    text: widget.route.description,
  );
  late final _terrain = TextEditingController(text: widget.route.terrain);
  late final _transport = TextEditingController(text: widget.route.transport);
  late final _supplies = TextEditingController(text: widget.route.supplies);
  late final List<CheckIn> _stops = widget.route.orderedStops(
    widget.controller.stopsFor(widget.route.id),
  );
  late String _difficulty = widget.route.difficulty;
  late String? _cover = widget.route.coverCheckInId;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.repository.updateHike(
        widget.route.id,
        (current) => current.copyWith(
          title: _title.text.trim(),
          description: _description.text.trim(),
          difficulty: _difficulty,
          terrain: _terrain.text.trim(),
          transport: _transport.text.trim(),
          supplies: _supplies.text.trim(),
          coverCheckInId: _cover,
          storyOrder: _stops.map((s) => s.id).toList(),
        ),
      );
      widget.controller.refresh();
      await widget.controller.recordEdited(widget.route.id);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => _error = '故事暂未保存，请重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = _stops.where((s) => s.allPhotoPaths.isNotEmpty).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('整理路线故事'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () async {
                        final draft = await Navigator.of(context)
                            .push<Map<String, String>>(
                              MaterialPageRoute(
                                builder: (_) => AiStoryDraft(
                                  controller: widget.controller,
                                  stops: _stops,
                                ),
                              ),
                            );
                        if (draft != null && mounted) {
                          setState(() {
                            _title.text = draft['title']!;
                            _description.text = draft['description']!;
                          });
                        }
                      },
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('用 AI 整理所选打卡'),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _title,
                maxLength: 60,
                decoration: const InputDecoration(labelText: '路线名称'),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? '请填写路线名称' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _description,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: '路线手记',
                  hintText: '写下沿途故事，或介绍这条路线哪里值得去。',
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '这些路线说明会在你主动分享或发布时进入副本；保存本机故事不会自动修改已有发布。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: Color(0xFF69776D),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                '选择封面',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              if (photos.isEmpty)
                const Text(
                  '添加有照片的打卡后，就可以选择封面。',
                  style: TextStyle(fontSize: 12),
                ),
              if (photos.isNotEmpty)
                SizedBox(
                  height: 112,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: photos.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 9),
                    itemBuilder: (context, index) {
                      final p = photos[index];
                      final selected = _cover == p.id;
                      return Semantics(
                        button: true,
                        selected: selected,
                        label: '${p.title}，${selected ? '当前封面' : '设为封面'}',
                        child: InkWell(
                          onTap: _saving
                              ? null
                              : () => setState(
                                  () => _cover = selected ? null : p.id,
                                ),
                          borderRadius: BorderRadius.circular(15),
                          child: Container(
                            width: 105,
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(
                                color: selected ? forest : Colors.transparent,
                                width: 2,
                              ),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: memoryPhoto(
                                    p.allPhotoPaths.firstOrNull,
                                  ),
                                ),
                                if (selected)
                                  const Positioned(
                                    right: 4,
                                    top: 4,
                                    child: Icon(
                                      Icons.check_circle,
                                      color: Colors.white,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 20),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text(
                  '补充出行信息（选填）',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: ['', '轻松', '适中', '较难'].contains(_difficulty)
                        ? _difficulty
                        : '',
                    decoration: const InputDecoration(labelText: '作者描述的难度'),
                    items: [
                      for (final value in ['', '轻松', '适中', '较难'])
                        DropdownMenuItem(
                          value: value,
                          child: Text(value.isEmpty ? '暂不填写' : value),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _difficulty = v ?? ''),
                  ),
                  const SizedBox(height: 14),
                  for (final item in [
                    (_terrain, '路况', '例如：石阶、土路，雨后湿滑'),
                    (_transport, '如何到达起点', '例如：公交站、停车点或入口说明'),
                    (_supplies, '补给与沿途提示', '例如：哪一段有饮水或休息点'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: TextFormField(
                        controller: item.$1,
                        maxLength: 300,
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: item.$2,
                          hintText: item.$3,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              const Text(
                '照片与故事顺序',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              const Text(
                '长按右侧手柄拖动；拍摄和记录时间保持原样。',
                style: TextStyle(fontSize: 12, color: Color(0xFF69776D)),
              ),
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: _stops.length,
                onReorder: (old, next) {
                  if (_saving) return;
                  setState(() {
                    if (next > old) next--;
                    final item = _stops.removeAt(old);
                    _stops.insert(next, item);
                  });
                },
                itemBuilder: (context, index) {
                  final stop = _stops[index];
                  return ListTile(
                    key: ValueKey(stop.id),
                    contentPadding: EdgeInsets.zero,
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: memoryPhoto(stop.photoPath),
                      ),
                    ),
                    title: Text(
                      stop.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      stop.note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: ReorderableDragStartListener(
                      index: index,
                      enabled: !_saving,
                      child: const Padding(
                        padding: EdgeInsets.all(10),
                        child: Icon(Icons.drag_handle),
                      ),
                    ),
                  );
                },
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '保存中…' : '保存路线故事'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [_title, _description, _terrain, _transport, _supplies]) {
      c.dispose();
    }
    super.dispose();
  }
}
