import 'dart:io';
import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../services/discover_entry.dart';
import '../services/offline_route_store.dart';
import '../services/route_recommendations.dart';
import '../widgets/route_gallery.dart';
import '../widgets/favorite_feedback.dart';
import 'route_detail.dart';

RouteGalleryItem favoriteItem(
  BuildContext context,
  AppController c,
  RouteCandidate value,
) {
  final entry = value.entry;
  return RouteGalleryItem(
    route: value.route,
    stops: value.stops,
    author: entry?.author,
    distance: entry?.distanceMeters,
    ascent: entry?.ascentMeters,
    compactStatus: entry == null
        ? (value.route.isDemo ? '推荐示例' : '我的路线')
        : '已收藏',
    onOpen: () => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RouteDetail(
          route: value.route,
          controller: c,
          externalStops: entry?.stops,
          readOnly: entry != null || value.route.isDemo,
          discoveryId: value.offline ? null : entry?.id,
          author: entry?.author,
          displayDistance: entry?.distanceMeters,
          originalLoader: entry == null || value.offline
              ? null
              : (point) {
                  final id = entry.photoIds[point.id],
                      root = c.repository.directoryPath;
                  return id == null || root == null
                      ? Future.value(null)
                      : c.computer?.originalPhoto(
                              id,
                              Directory('$root/discovery-photos'),
                            ) ??
                            Future.value(null);
                },
        ),
      ),
    ),
    menu: PopupMenuButton<String>(
      tooltip: '收藏操作',
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'remove', child: Text('取消收藏')),
      ],
      onSelected: (_) => toggleFavoriteWithFeedback(context, c, value.route.id),
    ),
  );
}

class FavoritesSection extends StatefulWidget {
  const FavoritesSection({
    super.key,
    required this.controller,
    this.fullPage = false,
  });
  final AppController controller;
  final bool fullPage;
  @override
  State<FavoritesSection> createState() => _FavoritesSectionState();
}

class _FavoritesSectionState extends State<FavoritesSection> {
  List<DiscoverEntry> _offline = [];
  String _query = '';
  final Set<String> _selected = {};
  bool _selecting = false;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = widget.controller,
        root = widget.controller.repository.directoryPath;
    if (root == null || !c.signedIn) return;
    final rows = await OfflineRouteStore(
      Directory('$root/offline-routes'),
    ).load();
    if (mounted && c.signedIn) setState(() => _offline = rows);
  }

  Future<void> _remove() async {
    final c = widget.controller,
        ids = {
          ..._selected,
        }.intersection(widget.controller.repository.favorites);
    if (ids.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('取消 ${ids.length} 条收藏？'),
        content: const Text('路线原始记录、作者发布和下载副本都会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('取消收藏'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      for (final id in ids) {
        if (c.repository.favorites.contains(id)) await c.toggleFavorite(id);
      }
      if (mounted) {
        setState(() {
          _selected.clear();
          _selecting = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已取消 ${ids.length} 条收藏，正在同步到账号')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('部分收藏未能保存，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final c = widget.controller,
          all = favoriteRoutes(widget.controller, offline: _offline);
      final found = all.where((v) => v.matches(_query)).toList();
      final unresolved = c.repository.favorites
          .difference(all.map((v) => v.route.id).toSet())
          .toList();
      final missing = unresolved
          .where(
            (id) =>
                '${c.accountFavorites[id]?.title ?? '未加载的收藏'} ${c.accountFavorites[id]?.author ?? ''}'
                    .toLowerCase()
                    .contains(_query.trim().toLowerCase()),
          )
          .toList();
      final selectedResults = {...found.map((v) => v.route.id), ...missing};
      final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.fullPage)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '想去的路线 · ${c.repository.favorites.length} 条',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (c.repository.favorites.isNotEmpty)
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            FavoritesSection(controller: c, fullPage: true),
                      ),
                    ),
                    child: const Text('查看全部'),
                  ),
              ],
            ),
          if (widget.fullPage) ...[
            TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索收藏路线、作者或沿途文字',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 12),
            Text(
              '找到 ${found.length + missing.length} 条收藏 · ${missing.length} 条暂不可用或待加载',
              style: const TextStyle(fontSize: 12),
            ),
          ],
          if (unresolved.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                '${unresolved.length} 条收藏当前不可用或待加载，已保留名称与原因。已下载副本可在“发现 → 已下载”查看。',
                style: TextStyle(fontSize: 12),
              ),
            ),
          if (all.isEmpty && unresolved.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('去“发现”里收藏一条下次想走的路线。'),
            )
          else if (_selecting) ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('全选搜索结果 · 已选 ${_selected.length} 条'),
              value:
                  selectedResults.isNotEmpty &&
                  selectedResults.every(_selected.contains),
              onChanged: _busy
                  ? null
                  : (checked) => setState(() {
                      if (checked == true) {
                        _selected.addAll(selectedResults);
                      } else {
                        _selected.removeAll(selectedResults);
                      }
                    }),
            ),
            for (final value in found)
              CheckboxListTile(
                value: _selected.contains(value.route.id),
                title: Text(value.route.title),
                subtitle: Text(
                  '${((value.entry?.distanceMeters ?? value.route.distanceMeters) / 1000).toStringAsFixed(2)} km',
                ),
                onChanged: _busy
                    ? null
                    : (checked) => setState(() {
                        if (checked == true) {
                          _selected.add(value.route.id);
                        } else {
                          _selected.remove(value.route.id);
                        }
                      }),
              ),
          ] else if (all.isNotEmpty)
            RouteGallery(
              preferences: c.galleryPreferences,
              preferenceKey: 'mine.favorites',
              items: (widget.fullPage ? found : all.take(4))
                  .map((v) => favoriteItem(context, c, v))
                  .toList(),
            ),
          for (final id
              in (widget.fullPage
                  ? missing
                  : missing.take((4 - all.take(4).length).clamp(0, 4))))
            Card(
              child: ListTile(
                leading: _selecting
                    ? Checkbox(
                        value: _selected.contains(id),
                        onChanged: _busy
                            ? null
                            : (v) => setState(() {
                                if (v == true) {
                                  _selected.add(id);
                                } else {
                                  _selected.remove(id);
                                }
                              }),
                      )
                    : const Icon(
                        Icons.route_outlined,
                        color: Color(0xFF8A8177),
                      ),
                title: Text(
                  c.accountFavorites[id]?.title ?? '未加载的收藏',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${c.accountFavorites[id]?.author ?? ''}\n${c.accountFavorites[id]?.available == false ? c.accountFavorites[id]!.reason : '路线暂未加载，或本机记录已移除。请刷新同步；自己的备份可在备份与恢复中查看。'}',
                  style: const TextStyle(fontSize: 12, height: 1.6),
                ),
                trailing: _selecting
                    ? null
                    : PopupMenuButton<String>(
                        tooltip: '不可用收藏操作',
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'remove',
                            child: Text('取消收藏'),
                          ),
                        ],
                        onSelected: (_) =>
                            toggleFavoriteWithFeedback(context, c, id),
                      ),
              ),
            ),
        ],
      );
      if (!widget.fullPage) return body;
      return Scaffold(
        appBar: AppBar(
          title: const Text('全部想去的路线'),
          actions: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _selecting = !_selecting;
                      _selected.clear();
                    }),
              child: Text(_selecting ? '完成' : '管理'),
            ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(20), children: [body]),
        bottomNavigationBar: !_selecting
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton(
                    onPressed: _busy || _selected.isEmpty ? null : _remove,
                    child: Text('取消收藏（${_selected.length}）'),
                  ),
                ),
              ),
      );
    },
  );
}
