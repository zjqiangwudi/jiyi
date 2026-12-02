import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../models.dart';
import '../widgets/route_gallery.dart';
import '../widgets/story_gallery.dart';
import '../widgets/memory_map.dart';

class RecordsLibrary extends StatefulWidget {
  const RecordsLibrary({
    super.key,
    required this.controller,
    this.moments = false,
    required this.routeItem,
    required this.onMoment,
  });
  final AppController controller;
  final bool moments;
  final RouteGalleryItem Function(BuildContext, HikeRecord) routeItem;
  final Future<void> Function(BuildContext, CheckIn) onMoment;
  @override
  State<RecordsLibrary> createState() => _RecordsLibraryState();
}

class _RecordsLibraryState extends State<RecordsLibrary> {
  String _query = '';
  bool _selecting = false, _busy = false;
  final Set<String> _selected = {};
  Future<void> _delete() async {
    final ids = {..._selected};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除 ${ids.length} ${widget.moments ? '个瞬间' : '条路线'}？'),
        content: Text(
          widget.moments
              ? '将删除所选本机打卡与不再使用的照片；NAS 备份与已发布副本保留。'
              : '将删除所选本机徒步、关联打卡与不再使用的照片；NAS 备份与已发布副本保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.controller.deleteBatch(
        routes: widget.moments ? {} : ids,
        moments: widget.moments ? ids : {},
      );
      if (mounted) {
        setState(() {
          _selected.clear();
          _selecting = false;
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _date(DateTime value) {
    final d = value.toLocal();
    return '$d ${d.year}/${d.month}/${d.day} ${d.month}月${d.day}日';
  }

  bool _matches(String value) =>
      value.toLowerCase().contains(_query.trim().toLowerCase());
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final stops =
          c.checkIns
              .where(
                (s) =>
                    !s.isDemo &&
                    _matches('${s.title} ${s.note} ${_date(s.createdAt)}'),
              )
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final routes =
          c.hikes
              .where(
                (r) =>
                    !r.isDemo &&
                    _matches(
                      '${r.title} ${r.description} ${_date(r.startedAt)} ${c.stopsFor(r.id).map((s) => '${s.title} ${s.note}').join(' ')}',
                    ),
              )
              .toList()
            ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
      final selectable = widget.moments
          ? stops.map((s) => s.id).toSet()
          : routes.where((r) => !r.isActive).map((r) => r.id).toSet();
      return Scaffold(
        appBar: AppBar(
          title: Text(widget.moments ? '全部打卡瞬间' : '全部徒步记录'),
          actions: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _selecting = !_selecting;
                      _selected.clear();
                    }),
              child: Text(_selecting ? '完成' : '批量管理'),
            ),
          ],
        ),
        bottomNavigationBar: !_selecting
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(_selected.clear),
                        child: const Text('清空选择'),
                      ),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _busy || _selected.isEmpty
                              ? null
                              : _delete,
                          icon: const Icon(Icons.delete_outline),
                          label: Text(
                            _busy ? '正在删除…' : '删除（${_selected.length}）',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: widget.moments ? '搜索打卡名称、文字或日期' : '搜索路线名称、沿途文字或日期',
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 14),
            Text(
              widget.moments
                  ? '${stops.length} 个瞬间 · ${stops.fold<int>(0, (n, s) => n + s.allPhotoPaths.length)} 张照片'
                  : '${routes.length} 条路线',
              style: const TextStyle(color: Color(0xFF69776D), fontSize: 12),
            ),
            const SizedBox(height: 12),
            if (widget.moments && stops.isEmpty) const Text('没有找到匹配的打卡。'),
            if (_selecting) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('全选当前搜索结果'),
                subtitle: Text('已选 ${_selected.length} 项 · 正在记录的徒步不可删除'),
                value:
                    selectable.isNotEmpty &&
                    selectable.every(_selected.contains),
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          _selected.addAll(selectable);
                        } else {
                          _selected.removeAll(selectable);
                        }
                      }),
              ),
              for (final row
                  in widget.moments
                      ? stops.map(
                          (s) => (
                            s.id,
                            s.title,
                            s.allPhotoPaths.firstOrNull,
                            false,
                          ),
                        )
                      : routes.map(
                          (r) => (
                            r.id,
                            r.title,
                            c
                                .stopsFor(r.id)
                                .expand((s) => s.allPhotoPaths)
                                .firstOrNull,
                            r.isActive,
                          ),
                        ))
                CheckboxListTile(
                  value: _selected.contains(row.$1),
                  title: Text(row.$2),
                  subtitle: row.$4 ? const Text('记录中，请先结束徒步') : null,
                  secondary: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 52,
                      height: 52,
                      child: memoryPhoto(row.$3),
                    ),
                  ),
                  onChanged: _busy || row.$4
                      ? null
                      : (v) => setState(() {
                          if (v == true) {
                            _selected.add(row.$1);
                          } else {
                            _selected.remove(row.$1);
                          }
                        }),
                ),
            ],
            if (!_selecting && widget.moments && stops.isNotEmpty)
              StoryGallery(
                preferences: c.galleryPreferences,
                preferenceKey: 'mine.moments',
                stops: stops,
                onOpen: (s) => widget.onMoment(context, s),
              ),
            if (!_selecting && !widget.moments)
              RouteGallery(
                preferences: c.galleryPreferences,
                preferenceKey: 'mine.routes',
                items: routes.map((r) => widget.routeItem(context, r)).toList(),
              ),
          ],
        ),
      );
    },
  );
}
