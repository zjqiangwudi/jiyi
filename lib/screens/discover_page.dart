import 'dart:io';
import 'account_gate.dart';
import '../services/route_recommendations.dart';
import 'package:flutter/material.dart';
import '../app_controller.dart';
import '../models.dart';
import '../services/computer_service.dart';
import '../services/discover_entry.dart';
import '../widgets/route_gallery.dart';
import '../widgets/favorite_feedback.dart';
import 'discovery_discussion.dart';
import '../services/offline_route_store.dart';
import '../services/platform_bridge.dart';
import 'route_detail.dart';

class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key, required this.controller});
  final AppController controller;
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  ComputerService? _loaded;
  List<DiscoverEntry> _offline = [];
  bool _downloadsOnly = false;
  String _query = '';
  bool _matches(HikeRecord r, String author) =>
      '${r.title} ${r.description} $author'.toLowerCase().contains(
        _query.trim().toLowerCase(),
      );
  String? _savingId;
  final _recommendations = RouteRecommendations();

  OfflineRouteStore? get _store {
    final root = widget.controller.repository.directoryPath;
    return root == null
        ? null
        : OfflineRouteStore(Directory('$root/offline-routes'));
  }

  @override
  void initState() {
    super.initState();
    _loadOffline();
  }

  Future<void> _loadOffline() async {
    final rows = await _store?.load() ?? <DiscoverEntry>[];
    if (mounted) setState(() => _offline = rows);
  }

  Future<void> _download(DiscoverEntry entry) async {
    if (!allowAccountAction(context, widget.controller) || _savingId != null) {
      return;
    }
    setState(() => _savingId = entry.id);
    try {
      final connection = widget.controller.computer;
      final store = _store;
      if (store == null) throw StateError('本地存储尚未准备好。');
      await widget.controller.withLocalFiles(
        () => store.save(
          entry,
          loadMissingPhoto: (id) async {
            final root = widget.controller.repository.directoryPath!;
            return widget.controller.computer?.originalPhoto(
              id,
              Directory('$root/discovery-photos'),
            );
          },
          isCurrent: () =>
              widget.controller.signedIn &&
              identical(connection, widget.controller.computer),
        ),
      );
      await _loadOffline();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('路线与照片已保存到手机，电脑离线后也可打开。道路底图仍需联网。')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '下载未完成：${error.toString().replaceFirst('FileSystemException: ', '')}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingId = null);
    }
  }

  Future<void> _removeDownload(DiscoverEntry entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除本机下载？'),
        content: const Text('只移除这份参考路线和下载照片，自己的徒步记录与圈内原始发布会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _store?.remove(entry.id);
      await _loadOffline();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('移除失败，请重试。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final recommended = _recommendations.select(c);
    if (c.computer != _loaded) {
      _loaded = c.computer;
      WidgetsBinding.instance.addPostFrameCallback((_) => c.loadDiscoveries());
    }
    return RefreshIndicator(
      onRefresh: () async {
        await _loadOffline();
        await c.loadDiscoveries();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 25, 20, 30),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '下一次，去这里',
                  style: TextStyle(fontSize: 27, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: c.loadingDiscoveries ? null : c.loadDiscoveries,
                tooltip: '刷新发现',
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const Text(
            '把喜欢的路线，变成下一次自己的脚步。',
            style: TextStyle(fontSize: 12, color: Color(0xFF69776D)),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('圈内发现'),
                selected: !_downloadsOnly,
                onSelected: (_) => setState(() => _downloadsOnly = false),
              ),
              ChoiceChip(
                label: Text('已下载 · ${_offline.length}'),
                selected: _downloadsOnly,
                onSelected: (_) => setState(() => _downloadsOnly = true),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜索路线、介绍或作者',
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 12),
          if (_downloadsOnly) ...[
            const Text(
              '保存的是已分享的路线、文字与照片，包含作者发布时的隐私裁剪。道路底图需联网；作者撤回后，本机下载不会自动删除。',
              style: TextStyle(
                fontSize: 12,
                height: 1.6,
                color: Color(0xFF69776D),
              ),
            ),
            if (_offline.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('还没有下载路线。在圈内路线卡片点击“下载到手机”，出发前先准备好。'),
              ),
            RouteGallery(
              preferences: c.galleryPreferences,
              preferenceKey: 'downloads.routes',
              items: _offline
                  .where((e) => _matches(e.route, e.author))
                  .map(
                    (e) => _item(e.route, e.stops, entry: e, downloaded: true),
                  )
                  .toList(),
            ),
          ],
          if (!_downloadsOnly) ...[
            if (c.computer == null)
              const Text(
                '登录后可浏览圈内路线、收藏并记录徒步。未登录时可查看下方推荐示例。',
                style: TextStyle(fontSize: 12, height: 1.6),
              ),
            if (c.loadingDiscoveries) const LinearProgressIndicator(),
            if (c.discoverError != null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '发现暂未刷新，请确认电脑服务已更新、在线。已加载内容继续保留。',
                  style: TextStyle(fontSize: 12, color: Color(0xFFB87E62)),
                ),
              ),
            RouteGallery(
              preferences: c.galleryPreferences,
              preferenceKey: 'discover.routes',
              items: c.discoveries
                  .where((e) => _matches(e.route, e.author))
                  .map((e) => _item(e.route, e.stops, entry: e))
                  .toList(),
            ),
            if (c.computer != null &&
                c.discoveries.isEmpty &&
                !c.loadingDiscoveries)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('圈内还没有发布的路线。打开自己的徒步记录，点击“发布到发现”。'),
              ),
            const SizedBox(height: 14),
            const Text('推荐路线', style: TextStyle(fontWeight: FontWeight.w600)),
            RouteGallery(
              preferences: c.galleryPreferences,
              preferenceKey: 'discover.recommended',
              items: recommended
                  .where((v) => _matches(v.route, v.entry?.author ?? ''))
                  .map((v) => _item(v.route, v.stops, entry: v.entry))
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }

  RouteGalleryItem _item(
    HikeRecord route,
    List<CheckIn> stops, {
    DiscoverEntry? entry,
    bool downloaded = false,
  }) {
    final c = widget.controller;
    return RouteGalleryItem(
      route: route,
      stops: stops,
      author: entry?.author ?? '迹忆精选 · 演示故事',
      distance: entry?.distanceMeters,
      ascent: entry?.ascentMeters,
      publishedAt: entry?.publishedAt,
      compactStatus: entry == null
          ? '推荐示例'
          : '${downloaded ? '已下载' : '圈内路线'} · ${entry.commentCount} 评论',
      onOpen: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RouteDetail(
            route: route,
            controller: c,
            externalStops: entry?.stops,
            readOnly: true,
            discoveryId: entry?.id,
            sourceLabel: entry == null ? '内置示例 · 只读参考' : null,
            author: entry?.author,
            displayDistance: entry?.distanceMeters,
            originalLoader: entry == null || downloaded
                ? null
                : (point) async {
                    final media = entry.photoIds[point.id],
                        root = c.repository.directoryPath;
                    if (media == null || root == null) return null;
                    return c.computer?.originalPhoto(
                      media,
                      Directory('$root/discovery-photos'),
                    );
                  },
          ),
        ),
      ),
      status: entry == null
          ? null
          : Text(
              downloaded
                  ? '离线副本 · 第 ${entry.revision} 版'
                  : '第 ${entry.revision} 版 · ${entry.commentCount} 条评论',
              style: const TextStyle(fontSize: 11, color: Color(0xFF69776D)),
            ),
      actions: [
        if (entry != null)
          TextButton.icon(
            onPressed: () => _shareDiscovery(entry),
            icon: const Icon(Icons.ios_share, size: 17),
            label: const Text('分享路线'),
          ),
        IconButton(
          onPressed: c.favoriteBusy.contains(route.id)
              ? null
              : () => toggleFavoriteWithFeedback(
                  context,
                  c,
                  route.id,
                  title: route.title,
                  author: entry?.author,
                ),
          tooltip: c.repository.favorites.contains(route.id) ? '取消收藏' : '收藏路线',
          icon: Icon(
            c.repository.favorites.contains(route.id)
                ? Icons.bookmark
                : Icons.bookmark_border,
          ),
        ),
        if (entry != null)
          TextButton(
            onPressed: _savingId != null
                ? null
                : () => downloaded ? _removeDownload(entry) : _download(entry),
            child: Text(
              _savingId == entry.id
                  ? '正在下载…'
                  : downloaded
                  ? '移除下载'
                  : _offline.any((e) => e.id == entry.id)
                  ? '更新下载'
                  : '下载路线',
            ),
          ),
        if (entry != null && !downloaded)
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    DiscoveryDiscussion(controller: c, discoveryId: entry.id),
              ),
            ),
            child: Text('评论 ${entry.commentCount}'),
          ),
        if (entry?.own == true && !downloaded)
          TextButton(
            onPressed: () => _withdraw(entry!),
            child: const Text('撤回'),
          ),
      ],
    );
  }

  Future<void> _shareDiscovery(DiscoverEntry entry) async {
    if (!allowAccountAction(context, widget.controller)) return;
    final connection = widget.controller.computer;
    if (connection == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('生成路线分享链接？'),
        content: const Text(
          '将把这份已经公开到圈内的路线副本生成一个 7 天有效的 H5 链接。链接持有人无需登录即可查看；原始私人记录不会包含在内。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('生成并分享'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final url = await connection.shareDiscovery(entry.id);
      if (!mounted || !identical(connection, widget.controller.computer)) {
        return;
      }
      await PlatformBridge.shareText('${entry.route.title}\n$url');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              connection.baseUrl.startsWith('https://')
                  ? '已打开系统分享，可发送这条 7 天有效的路线链接。'
                  : '已打开系统分享；当前是局域网地址，朋友在外网无法打开此链接。',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('分享链接生成失败：${error.toString().replaceFirst('Bad state: ', '')}')),
        );
      }
    }
  }

  Future<void> _withdraw(DiscoverEntry entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤回发现路线？'),
        content: const Text('圈内将不再看到这份发现副本；其中的评论和更新记录也会删除，无法恢复。自己的原始记录保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('撤回'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.controller.withdrawDiscovery(entry.id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('撤回失败，请检查电脑连接。')));
      }
    }
  }
}
