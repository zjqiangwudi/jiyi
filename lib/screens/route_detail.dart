import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../app_controller.dart';
import '../services/formatting.dart';
import 'account_gate.dart';
import '../widgets/favorite_feedback.dart';
import '../widgets/comment_preview.dart';
import '../models.dart';
import '../services/platform_bridge.dart';
import '../services/share_service.dart';
import '../widgets/memory_map.dart';
import '../widgets/story_gallery.dart';
import '../services/route_follow.dart';
import '../widgets/record_visibility.dart';
import '../widgets/hike_title_dialog.dart';
import 'route_story_editor.dart';
import '../services/route_export.dart';

class RouteDetail extends StatefulWidget {
  const RouteDetail({
    super.key,
    required this.route,
    required this.controller,
    this.externalStops,
    this.readOnly = false,
    this.author,
    this.displayDistance,
    this.originalLoader,
    this.sourceLabel,
    this.discoveryId,
  });

  final HikeRecord route;
  final AppController controller;
  final List<CheckIn>? externalStops;
  final bool readOnly;
  final String? author;
  final String? sourceLabel;
  final String? discoveryId;
  final double? displayDistance;
  final Future<String?> Function(CheckIn)? originalLoader;

  @override
  State<RouteDetail> createState() => _RouteDetailState();
}

class _RouteDetailState extends State<RouteDetail> {
  String? _selectedId;

  @override
  void initState() {
    super.initState();
    if (!widget.readOnly && !widget.route.isDemo) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.loadRecordStatuses(force: true);
      });
    }
  }

  Future<void> _rename() async {
    final title = await showHikeTitleDialog(
      context,
      initialTitle: _route.title,
    );
    if (title == null || !mounted) return;
    try {
      await widget.controller.renameHike(_route.id, title);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('名称已保存。已有电脑备份、发现副本和分享链接需另行更新。')),
        );
      }
    } catch (error) {
      _error(error);
    }
  }

  HikeRecord get _route => widget.readOnly
      ? widget.route
      : widget.controller.routeById(widget.route.id) ?? widget.route;

  List<CheckIn> get _stops => _route.orderedStops(
    widget.externalStops ?? widget.controller.stopsFor(widget.route.id),
  );

  Future<void> _publishDiscover() async {
    final c = widget.controller;
    if (c.computer == null) {
      _error(StateError('先在“我的 → 连接我的电脑”中登录，再发布到圈内发现。'));
      return;
    }
    final selected = <String>{};
    final existing = c.recordStatuses[_route.id];
    final videos = (existing?.selection?['attachmentIds'] as List? ?? [])
        .whereType<String>()
        .toList();
    final selectedVideos = videos.toSet();
    selected.addAll(
      (existing?.selection?['selectedCheckInIds'] as List? ?? [])
          .whereType<String>()
          .where((id) => _stops.any((s) => s.id == id)),
    );
    var updateNote = '';
    var hide = existing?.selection?['hideEndpoints'] == true, busy = false;
    String? failure;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              22,
              0,
              22,
              24 + MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  existing?.published == true ? '更新圈内发现' : '发布到圈内发现',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  '完整记录备份为仅自己；发现里另外发布你勾选的内容，圈内成员可以查看并跟走。修改备份可见范围不会撤下发现副本。',
                  style: TextStyle(fontSize: 12, height: 1.7),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: hide,
                  onChanged: busy
                      ? null
                      : (v) => update(() => hide = v ?? false),
                  title: const Text('隐藏起终点附近 100 米'),
                  subtitle: const Text(
                    '仅裁剪轨迹与打卡位置；说明文字里的地址需自行检查。隐藏首尾后，环线可能不再闭合。',
                  ),
                ),
                const Text(
                  '选择公开的沿途打卡（不选则只发布路线）',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                if (existing?.published == true && existing?.selection == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '这条路线发布于旧版，未保存素材选择。请重新勾选本次要保留在发现里的打卡；旧版更新历史无法补回。',
                      style: TextStyle(fontSize: 12, height: 1.6),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '已选 ${selected.length} / ${_stops.length}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: busy || _stops.isEmpty
                          ? null
                          : () => update(() {
                              selected.addAll(_stops.map((s) => s.id));
                            }),
                      child: const Text('全选'),
                    ),
                    TextButton(
                      onPressed: busy || selected.isEmpty
                          ? null
                          : () => update(selected.clear),
                      child: const Text('清空'),
                    ),
                  ],
                ),
                for (final stop in _stops)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: selected.contains(stop.id),
                    onChanged: busy
                        ? null
                        : (v) => update(
                            () => v == true
                                ? selected.add(stop.id)
                                : selected.remove(stop.id),
                          ),
                    title: Text(stop.title),
                    subtitle: Text(
                      stop.allPhotoPaths.isEmpty
                          ? '文字与位置'
                          : '${stop.allPhotoPaths.length} 张照片、文字与位置',
                    ),
                  ),
                if (failure != null)
                  Text(
                    failure!,
                    style: const TextStyle(color: clay, fontSize: 12),
                  ),
                if (videos.isNotEmpty) ...[
                  const Text('上次发布的视频'),
                  for (final (index, id) in videos.indexed)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: selectedVideos.contains(id),
                      onChanged: busy
                          ? null
                          : (v) => update(() {
                              if (v == true) {
                                selectedVideos.add(id);
                              } else {
                                selectedVideos.remove(id);
                              }
                            }),
                      title: Text('沿途视频 ${index + 1}'),
                    ),
                ],
                const SizedBox(height: 12),
                if (existing?.published == true) ...[
                  const Text(
                    '本机修改不会自动改变发现内容。确认后更新同一条发布，评论会保留；更新记录只展示公开的变化。',
                    style: TextStyle(fontSize: 12, height: 1.6),
                  ),
                  TextField(
                    maxLength: 160,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: '本次更新说明（选填）',
                      hintText: '例如：补充了补给点和路况',
                    ),
                    onChanged: (v) => updateNote = v,
                  ),
                ],
                FilledButton(
                  onPressed: busy
                      ? null
                      : () async {
                          update(() => busy = true);
                          try {
                            await c.computer!.publishDiscover(
                              _route,
                              _stops,
                              selectedIds: selected.toList(),
                              hideEndpoints: hide,
                              updateNote: updateNote,
                              attachmentIds: selectedVideos.toList(),
                            );
                            await c.loadDiscoveries(force: true);
                            await c.loadRecordStatuses(force: true);
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('已发布到发现，其他圈内成员可以查看。'),
                                ),
                              );
                            }
                          } catch (error) {
                            if (ctx.mounted) {
                              update(() => failure = _readableError(error));
                            }
                          } finally {
                            if (ctx.mounted) update(() => busy = false);
                          }
                        },
                  child: Text(
                    busy
                        ? '正在备份与发布…'
                        : existing?.published == true
                        ? '确认更新'
                        : '确认发布',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _follow() async {
    if (!allowAccountAction(context, widget.controller)) return;
    final c = widget.controller;
    if (c.activeHike != null) {
      _error(StateError('请先结束当前徒步，再开始跟走。'));
      return;
    }
    var mode = FollowMode.forward,
        reverseLoop = false,
        nearest = true,
        busy = false;
    String? failure;
    final loop = RouteFollowService.canLoop(_route);
    var hikeTitle = '跟走 · ${_route.title}';
    hikeTitle = String.fromCharCodes(hikeTitle.runes.take(60));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              22,
              0,
              22,
              24 + MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '走这条路线',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                const Text(
                  '蓝色虚线是参考路线，橙色实线是你实际走过的轨迹。累计里程从零开始，只计算本次定位。',
                  style: TextStyle(fontSize: 12, height: 1.7),
                ),
                const SizedBox(height: 15),
                TextFormField(
                  initialValue: hikeTitle,
                  maxLength: 60,
                  enabled: !busy,
                  decoration: const InputDecoration(labelText: '这次徒步的名称'),
                  onChanged: (value) => hikeTitle = value,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<FollowMode>(
                  initialValue: mode,
                  decoration: const InputDecoration(labelText: '行走方式'),
                  items: [
                    const DropdownMenuItem(
                      value: FollowMode.forward,
                      child: Text('正向走 · 原起点到终点'),
                    ),
                    const DropdownMenuItem(
                      value: FollowMode.reverse,
                      child: Text('反向走 · 原终点到起点'),
                    ),
                    DropdownMenuItem(
                      value: FollowMode.loop,
                      enabled: loop,
                      child: Text(loop ? '走环线 · 选择切入点' : '走环线 · 仅闭合路线可用'),
                    ),
                  ],
                  onChanged: busy
                      ? null
                      : (v) => update(() => mode = v ?? FollowMode.forward),
                ),
                if (mode == FollowMode.loop) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: nearest,
                    onChanged: busy ? null : (v) => update(() => nearest = v),
                    title: const Text('从离当前位置最近的轨迹点切入'),
                    subtitle: const Text('关闭后从原始起点开始。'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: reverseLoop,
                    onChanged: busy
                        ? null
                        : (v) => update(() => reverseLoop = v),
                    title: const Text('反方向绕行'),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  '保留原路线的断点，不会自动补路或提供逐路口导航。',
                  style: TextStyle(fontSize: 11, color: Color(0xFF69776D)),
                ),
                if (failure != null)
                  Text(
                    failure!,
                    style: const TextStyle(color: clay, fontSize: 12),
                  ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          if (hikeTitle.trim().isEmpty) {
                            update(() => failure = '请填写这次徒步的名称。');
                            return;
                          }
                          update(() => busy = true);
                          try {
                            final position = mode == FollowMode.loop && nearest
                                ? await c.locate()
                                : c.currentLocation;
                            final plan = RouteFollowService.buildPlan(
                              _route,
                              stops: _stops,
                              mode: mode,
                              currentLocation: position,
                              startIndex: mode == FollowMode.loop && !nearest
                                  ? 0
                                  : null,
                              reverseLoop: reverseLoop,
                            );
                            await c.startHike(
                              followPlan: plan,
                              title: hikeTitle,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              Navigator.of(
                                context,
                              ).popUntil((route) => route.isFirst);
                            }
                          } catch (error) {
                            if (ctx.mounted) {
                              update(() => failure = _readableError(error));
                            }
                          } finally {
                            if (ctx.mounted) update(() => busy = false);
                          }
                        },
                  icon: const Icon(Icons.hiking),
                  label: Text(busy ? '正在开始…' : '开始跟走'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _backup() async {
    final computer = widget.controller.computer;
    if (computer == null) {
      _error(StateError('请先在“我的 → 连接我的电脑”中登录。'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('备份到我的电脑'),
        content: const Text(
          '将完整原始轨迹、沿途文字和照片保存到已连接的电脑，默认私人可见。重复备份会更新同一条记录并恢复为私人可见。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('备份'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 18),
              Expanded(child: Text('正在保存到电脑，请保持连接…')),
            ],
          ),
        ),
      ),
    );
    Object? failure;
    try {
      await widget.controller.backupRoute(_route.id);
      await widget.controller.loadRecordStatuses(force: true);
    } catch (error) {
      failure = error;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    if (failure != null) {
      _error(failure);
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已备份到电脑，私人记录仍保留在手机。')));
    }
  }

  void _select(CheckIn point) {
    setState(() => _selectedId = point.id);
    openStoryViewer(
      context,
      _stops,
      initialIndex: _stops.indexWhere((s) => s.id == point.id),
      originalLoader: widget.originalLoader,
    );
  }

  void _error(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_readableError(error)),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _shareDiscovery() async {
    if (!allowAccountAction(context, widget.controller)) return;
    final connection = widget.controller.computer;
    final discoveryId = widget.discoveryId;
    if (connection == null || discoveryId == null) {
      _error(StateError('请先连接电脑／NAS 并登录，再分享圈内路线。'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('分享这条发现路线？'),
        content: const Text(
          '将生成一个 7 天有效的 H5 链接。链接持有人无需登录即可查看这份已发布的路线副本；私人原始记录不会分享。',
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
      final url = await connection.shareDiscovery(discoveryId);
      if (!mounted || !identical(connection, widget.controller.computer)) {
        return;
      }
      await PlatformBridge.shareText('${_route.title}\n$url');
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
      _error(
        StateError(
          '分享链接生成失败：${_readableError(error)}',
        ),
      );
    }
  }

  String _readableError(Object error) =>
      error.toString().replaceFirst('Bad state: ', '');

  Future<void> _shareOptions() async {
    var hideEndpoints = true;
    var includeStories = true;
    var busy = false;
    String? failure;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, update) {
          final configured =
              widget.controller.computer != null ||
              widget.controller.shareBaseUrl.trim().isNotEmpty;
          Future<void> run(Future<void> Function() action) async {
            update(() {
              busy = true;
              failure = null;
            });
            try {
              await action();
            } catch (error) {
              if (sheetContext.mounted) {
                update(() => failure = _readableError(error));
              }
            } finally {
              if (sheetContext.mounted) update(() => busy = false);
            }
          }

          final route = _route;
          final stops = _stops;
          return SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                22,
                0,
                22,
                22 + MediaQuery.viewInsetsOf(sheetContext).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '把这条路分享出去',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '选择这次分享的内容，私人原始记录继续留在手机。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: hideEndpoints,
                    onChanged: busy
                        ? null
                        : (value) =>
                              update(() => hideEndpoints = value ?? true),
                    title: const Text(
                      '隐藏起终点附近位置',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: const Text(
                      '裁剪起终点附近各约 100 米；不会自动隐藏说明文字中的地址',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: includeStories,
                    onChanged: busy
                        ? null
                        : (value) =>
                              update(() => includeStories = value ?? true),
                    title: const Text(
                      '包含沿途照片与故事',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: Text(
                      '原路线共 ${stops.length} 个瞬间；隐藏区域的打卡会一并排除',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            final path = await ShareService.exportHtml(
                              route,
                              stops,
                              hideEndpoints: hideEndpoints,
                              includeStories: includeStories,
                            );
                            await PlatformBridge.previewHtml(path);
                          }),
                    icon: const Icon(Icons.public_outlined, size: 19),
                    label: const Text('预览离线手记（轨迹简图）'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            final path = await ShareService.exportHtml(
                              route,
                              stops,
                              hideEndpoints: hideEndpoints,
                              includeStories: includeStories,
                            );
                            await PlatformBridge.shareFile(
                              path,
                              'text/html',
                              text: '${route.title} · 迹忆路线手记',
                            );
                          }),
                    icon: const Icon(Icons.file_present_outlined, size: 19),
                    label: const Text('分享离线网页文件（轨迹简图）'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => run(
                            () => _poster(
                              hideEndpoints: hideEndpoints,
                              includeStories: includeStories,
                            ),
                          ),
                    icon: const Icon(Icons.image_outlined, size: 19),
                    label: const Text('生成路线长图'),
                  ),
                  const SizedBox(height: 17),
                  Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Text(
                      configured
                          ? '点击“生成在线链接”后，会将本次选中的路线、文字与照片上传到你配置的分享服务。'
                          : '还未配置分享服务。H5 预览、HTML 文件和路线图片已可使用；在线链接需要在“我的 → 分享服务”设置服务地址。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.6,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 9),
                  FilledButton.tonalIcon(
                    onPressed: busy || !configured
                        ? null
                        : () => run(() async {
                            final computer = widget.controller.computer;
                            final url = computer != null
                                ? await computer.publish(
                                    route,
                                    stops,
                                    hideEndpoints: hideEndpoints,
                                    includeStories: includeStories,
                                  )
                                : await ShareService.publish(
                                    route,
                                    stops,
                                    hideEndpoints: hideEndpoints,
                                    includeStories: includeStories,
                                    baseUrl: widget.controller.shareBaseUrl,
                                  );
                            if (url == null) {
                              throw StateError('请先在“我的”配置分享服务地址。');
                            }
                            if (mounted) await _showLink(url);
                          }),
                    icon: const Icon(Icons.link, size: 19),
                    label: Text(
                      widget.controller.computer != null
                          ? '生成电脑分享链接（7 天）'
                          : '生成在线链接',
                    ),
                  ),
                  if (busy) ...[
                    const SizedBox(height: 12),
                    const Center(
                      child: SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ],
                  if (failure != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      failure!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showLink(String url) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('分享链接已生成'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(url),
          if (url.startsWith('http://'))
            const Padding(
              padding: EdgeInsets.only(top: 14),
              child: Text(
                '当前为局域网测试链接。朋友在外面使用手机流量时，需要另行配置外网入口。',
                style: TextStyle(fontSize: 12, height: 1.6),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: url));
            if (dialogContext.mounted) Navigator.pop(dialogContext);
          },
          child: const Text('复制链接'),
        ),
        TextButton(
          onPressed: () async {
            try {
              await PlatformBridge.openUrl(url);
            } catch (error) {
              _error(error);
            }
          },
          child: const Text('打开'),
        ),
        FilledButton(
          onPressed: () async {
            try {
              await PlatformBridge.shareText('${_route.title}\n$url');
            } catch (error) {
              _error(error);
            }
          },
          child: const Text('分享'),
        ),
      ],
    ),
  );

  Future<void> _poster({
    bool hideEndpoints = true,
    bool includeStories = true,
  }) async {
    final payload = await ShareService.publicPayload(
      _route,
      _stops,
      hideEndpoints: hideEndpoints,
      includeStories: includeStories,
    );
    final safe = await _SafePosterData.fromPayload(payload);
    if (!mounted) return;
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => _PosterPreview(data: safe)));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final route = _route;
      final stops = _stops;
      final validPoints = route.points.where((p) => p.valid).toList();
      final favorite = widget.controller.repository.favorites.contains(
        route.id,
      );
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return Scaffold(
        appBar: AppBar(
          title: const Text('路线手记'),
          actions: [
            if (!widget.readOnly && !route.isDemo)
              IconButton(
                tooltip: '修改徒步名称',
                onPressed: _rename,
                icon: const Icon(Icons.edit_outlined, color: forest),
              ),
            if (!widget.readOnly && !route.isDemo)
              IconButton(
                tooltip: '备份到我的电脑',
                onPressed: _backup,
                icon: const Icon(Icons.backup_outlined, color: forest),
              ),
            IconButton(
              tooltip: favorite ? '取消收藏' : '收藏路线',
              onPressed: widget.controller.favoriteBusy.contains(route.id)
                  ? null
                  : () => toggleFavoriteWithFeedback(
                      context,
                      widget.controller,
                      route.id,
                      title: route.title,
                      author: widget.author,
                    ),
              icon: Icon(
                favorite ? Icons.bookmark : Icons.bookmark_border,
                color: forest,
              ),
            ),
            IconButton(
              tooltip: widget.readOnly ? '分享这条发现路线' : '分享整条路线',
              onPressed: widget.readOnly
                  ? widget.discoveryId == null
                        ? null
                        : _shareDiscovery
                  : validPoints.length < 2
                  ? null
                  : _shareOptions,
              icon: const Icon(Icons.ios_share, color: forest),
            ),
            const SizedBox(width: 6),
          ],
        ),
        bottomNavigationBar: widget.readOnly
            ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: FilledButton.icon(
                    onPressed: validPoints.length < 2 ? null : _follow,
                    icon: const Icon(Icons.hiking),
                    label: const Text('走这条路线'),
                  ),
                ),
              )
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: validPoints.length < 2
                              ? null
                              : () async {
                                  try {
                                    await _poster();
                                  } catch (error) {
                                    _error(error);
                                  }
                                },
                          icon: const Icon(Icons.image_outlined, size: 18),
                          label: const Text('路线长图'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: validPoints.length < 2
                              ? null
                              : _shareOptions,
                          icon: const Icon(Icons.link, size: 18),
                          label: const Text('分享路线'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 25),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Icon(Icons.lock_outline, size: 13, color: forest),
                    Text(
                      widget.readOnly
                          ? widget.sourceLabel ??
                                '圈内路线 · ${widget.author ?? '圈内成员'}'
                          : '我的路线手记',
                      style: TextStyle(color: forest, fontSize: 12),
                    ),
                    if (route.isDemo)
                      const _Badge('示例路线')
                    else if (!widget.readOnly)
                      Text(
                        '${route.startedAt.month}月${route.startedAt.day}日',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                  ],
                ),
                if (!widget.readOnly && !route.isDemo)
                  RecordVisibilityBadge(
                    controller: widget.controller,
                    routeId: route.id,
                  ),
                const SizedBox(height: 10),
                Text(
                  route.title,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  route.description.isEmpty
                      ? '走过的路，和沿途想留下的喜欢。'
                      : route.description,
                  style: TextStyle(fontSize: 13, color: muted),
                ),
                if (!widget.readOnly && !route.isDemo)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => RouteStoryEditor(
                              controller: widget.controller,
                              route: _route,
                            ),
                          ),
                        );
                        if (mounted) setState(() {});
                      },
                      icon: const Icon(Icons.auto_stories_outlined, size: 18),
                      label: const Text('整理路线故事'),
                    ),
                  ),
                if ([
                  route.difficulty,
                  route.terrain,
                  route.transport,
                  route.supplies,
                ].any((v) => v.isNotEmpty))
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final item in [
                          ('作者描述', route.difficulty),
                          ('路况', route.terrain),
                          ('起点交通', route.transport),
                          ('补给提示', route.supplies),
                        ])
                          if (item.$2.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Text(
                                '${item.$1} · ${item.$2}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  height: 1.6,
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                const SizedBox(height: 18),
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: SizedBox(
                    height: 325,
                    child: validPoints.isEmpty
                        ? ColoredBox(
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerLow,
                            child: const Center(
                              child: Padding(
                                padding: EdgeInsets.all(25),
                                child: Text(
                                  '还没有记录到轨迹\n位置就绪后会自动显示',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          )
                        : MemoryMap(
                            points: route.points,
                            currentLocation: route.isDemo
                                ? null
                                : widget.controller.currentLocation,
                            referencePoints:
                                route.followPlan?.referencePoints ?? [],
                            checkIns: stops,
                            selectedId: _selectedId,
                            onSelect: _select,
                            isDemo: route.isDemo,
                            fitPadding: const EdgeInsets.fromLTRB(
                              34,
                              80,
                              34,
                              48,
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 18),
                _Metrics(
                  distance: widget.displayDistance ?? route.distanceMeters,
                  elapsedSeconds: route.elapsedSeconds,
                  ascent: route.ascentMeters,
                ),
                if (route.points.indexed.any(
                  (entry) =>
                      entry.$1 > 0 &&
                      entry.$2.timestamp
                              .difference(route.points[entry.$1 - 1].timestamp)
                              .inSeconds >
                          180,
                ))
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text(
                      '轨迹中有超过三分钟的定位缺口，已分段保留，不自动补画未记录的路线。',
                      style: TextStyle(fontSize: 12, color: clay),
                    ),
                  ),
                const SizedBox(height: 23),
                FilledButton.icon(
                  onPressed: validPoints.length < 2 ? null : _follow,
                  icon: const Icon(Icons.hiking),
                  label: const Text('走这条路线 · 正向 / 反向 / 环线'),
                ),
                if (!widget.readOnly && !route.isDemo)
                  TextButton.icon(
                    onPressed: route.isActive || validPoints.length < 2
                        ? null
                        : _publishDiscover,
                    icon: const Icon(Icons.explore_outlined),
                    label: Text(
                      widget.controller.recordStatuses[route.id]?.published ==
                              true
                          ? '更新发现内容'
                          : '发布到发现',
                    ),
                  ),
                const SizedBox(height: 12),
                if ((widget.discoveryId ??
                        widget
                            .controller
                            .recordStatuses[route.id]
                            ?.discoveryId) !=
                    null)
                  CommentPreview(
                    controller: widget.controller,
                    discoveryId:
                        (widget.discoveryId ??
                        widget
                            .controller
                            .recordStatuses[route.id]!
                            .discoveryId)!,
                  ),
                if (!widget.readOnly && validPoints.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('导出完整原始轨迹？'),
                          content: const Text(
                            'GPX 包含原始位置和可用的时间、海拔，不进行起终点隐藏。文件由你选择保存或发送给谁。',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('导出 GPX'),
                            ),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      try {
                        final path = await RouteExport.exportGpx(_route);
                        await PlatformBridge.shareFile(
                          path,
                          'application/gpx+xml',
                          text: _route.title,
                        );
                      } catch (error) {
                        _error(error);
                      }
                    },
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: const Text('导出 GPX 轨迹'),
                  ),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '沿途，值得停一停',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '${stops.length} 个瞬间',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (stops.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      '徒步中随手“记一刻”，照片与故事会留在这条路上。',
                      style: TextStyle(fontSize: 13, height: 1.7, color: muted),
                    ),
                  ),
                if (stops.isNotEmpty)
                  StoryGallery(
                    preferences: widget.controller.galleryPreferences,
                    preferenceKey: 'route.stories',
                    stops: stops,
                    originalLoader: widget.originalLoader,
                  ),
                if (validPoints.length < 2)
                  Text(
                    '至少记录两个有效轨迹点后，可以生成分享页和路线图。',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                const SizedBox(height: 10),
                if (route.isDemo) ...[
                  const SizedBox(height: 12),
                  Text(
                    '示例几何来自 OSM 路网，照片与故事为演示内容；未采集实际耗时与海拔。',
                    style: TextStyle(fontSize: 11, height: 1.6, color: muted),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

String _readableError(Object error) {
  if (error is PlatformException) {
    return error.message ?? '此操作暂时不可用，请稍后再试。';
  }
  return error.toString().replaceFirst(
    RegExp(r'^(Bad state: |FormatException: )'),
    '',
  );
}

String _duration(int seconds) {
  if (seconds <= 0) return '—';
  return durationClock(seconds);
}

class _Metrics extends StatelessWidget {
  const _Metrics({
    required this.distance,
    required this.elapsedSeconds,
    required this.ascent,
  });

  final double distance;
  final int elapsedSeconds;
  final double? ascent;

  @override
  Widget build(BuildContext context) {
    final values = [
      ((distance / 1000).toStringAsFixed(2), '累计公里'),
      (_duration(elapsedSeconds), '记录时长'),
      (ascent == null ? '—' : '${ascent!.round()} m', '累计爬升'),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: values
          .map(
            (value) => Expanded(
              child: Column(
                children: [
                  Text(
                    value.$1,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value.$2,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }
}

class _StoryRow extends StatelessWidget {
  const _StoryRow({required this.point, required this.number});
  final CheckIn point;
  final int number;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (point.photoPath != null) ...[
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 77,
            height: 91,
            child: memoryPhoto(point.photoPath),
          ),
        ),
        const SizedBox(width: 12),
      ],
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '打卡 $number',
              style: const TextStyle(fontSize: 11, color: forest),
            ),
            Text(
              point.title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            if (point.note.isNotEmpty)
              Text(
                point.note,
                style: const TextStyle(fontSize: 12, height: 1.65),
              ),
          ],
        ),
      ),
    ],
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: forest.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(label, style: const TextStyle(fontSize: 11, color: forest)),
  );
}

/// Only values from the already-redacted public payload enter a PNG poster.
class _SafePosterData {
  _SafePosterData({
    required this.title,
    required this.points,
    required this.stops,
    required this.distance,
    required this.elapsedSeconds,
    required this.ascent,
    required this.hideEndpoints,
    required this.isDemo,
  });
  final String title;
  final List<GeoSample> points;
  final List<CheckIn> stops;
  final double distance;
  final int elapsedSeconds;
  final double? ascent;
  final bool hideEndpoints;
  final bool isDemo;

  static Future<_SafePosterData> fromPayload(
    Map<String, dynamic> payload,
  ) async {
    final temporary = await getTemporaryDirectory();
    final directory = Directory(
      '${temporary.path}/public-poster-${DateTime.now().microsecondsSinceEpoch}',
    );
    await directory.create();
    final points = <GeoSample>[];
    final segments = payload['segments'] as List;
    final clock = DateTime.utc(2026);
    for (var i = 0; i < segments.length; i++) {
      for (final coordinate in segments[i] as List) {
        final p = coordinate as List;
        points.add(
          GeoSample(
            latitude: (p[1] as num).toDouble(),
            longitude: (p[0] as num).toDouble(),
            timestamp: clock,
            provider: 'public-share',
            segment: i,
          ),
        );
      }
    }
    final stops = <CheckIn>[];
    final stories = payload['stories'] as List;
    for (var i = 0; i < stories.length; i++) {
      final story = Map<String, dynamic>.from(stories[i] as Map);
      final uri = story['photoDataUri'] as String?;
      String? path;
      if (uri != null && uri.startsWith('data:image/png;base64,')) {
        final file = File('${directory.path}/photo-$i.png');
        await file.writeAsBytes(
          base64Decode(uri.substring(uri.indexOf(',') + 1)),
          flush: true,
        );
        path = file.path;
      }
      final coordinate = story['coordinate'] as List?;
      stops.add(
        CheckIn(
          id: 'public-$i',
          title: story['title'] as String? ?? '路上的一刻',
          note: story['note'] as String? ?? '',
          photoPath: path,
          createdAt: clock,
          location: coordinate == null
              ? null
              : GeoSample(
                  latitude: (coordinate[1] as num).toDouble(),
                  longitude: (coordinate[0] as num).toDouble(),
                  timestamp: clock,
                  provider: 'public-share',
                ),
        ),
      );
    }
    return _SafePosterData(
      title: payload['title'] as String? ?? '路线手记',
      points: points,
      stops: stops,
      distance: (payload['distanceMeters'] as num).toDouble(),
      elapsedSeconds: (payload['elapsedSeconds'] as num?)?.toInt() ?? 0,
      ascent: (payload['ascentMeters'] as num?)?.toDouble(),
      hideEndpoints: payload['hiddenEndpoints'] == true,
      isDemo: payload['isDemo'] == true,
    );
  }
}

class _PosterPreview extends StatefulWidget {
  const _PosterPreview({required this.data});
  final _SafePosterData data;
  @override
  State<_PosterPreview> createState() => _PosterPreviewState();
}

class _PosterPreviewState extends State<_PosterPreview> {
  final _boundary = GlobalKey();
  bool _saving = false;
  String? _failure;

  Future<void> _export() async {
    setState(() {
      _saving = true;
      _failure = null;
    });
    ui.Image? image;
    try {
      await precacheImage(
        const AssetImage('assets/map/demo_basemap.png'),
        context,
      );
      for (final point in widget.data.stops) {
        if (point.photoPath != null && mounted) {
          await precacheImage(FileImage(File(point.photoPath!)), context);
        }
      }
      await WidgetsBinding.instance.endOfFrame;
      final render = _boundary.currentContext?.findRenderObject();
      if (render is! RenderRepaintBoundary) {
        throw StateError('路线图尚未绘制完成，请稍后重试。');
      }
      if (render.size.height > 16000) {
        throw StateError('本次故事太多，建议通过 H5 或 HTML 文件分享。');
      }
      final ratio = render.size.height > 7000 ? 1.0 : 2.0;
      image = await render.toImage(pixelRatio: ratio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('路线图片暂时无法生成，请重试。');
      final temporary = await getTemporaryDirectory();
      final file = File(
        '${temporary.path}/jiyi-route-${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
      await PlatformBridge.shareFile(
        file.path,
        'image/png',
        text: '${widget.data.title} · 迹忆路线手记',
      );
    } catch (error) {
      if (mounted) setState(() => _failure = _readableError(error));
    } finally {
      image?.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    return Scaffold(
      appBar: AppBar(title: const Text('路线长图')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_failure != null) ...[
                Text(
                  _failure!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (!data.isDemo)
                const Padding(
                  padding: EdgeInsets.only(bottom: 7),
                  child: Text(
                    '请确认底图加载完成后，再生成并分享图片。',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _export,
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.ios_share, size: 19),
                  label: Text(_saving ? '正在生成图片…' : '生成 PNG 并分享'),
                ),
              ),
            ],
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: RepaintBoundary(
          key: _boundary,
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '迹忆',
                        style: TextStyle(
                          color: forest,
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 3,
                        ),
                      ),
                      const SizedBox(height: 23),
                      Text(
                        data.isDemo ? '路线手记 · 示例长图' : '路线手记',
                        style: const TextStyle(color: forest, fontSize: 11),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        data.title,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text('把路上的喜欢，留下来。', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
                SizedBox(
                  height: 320,
                  child: MemoryMap(
                    points: data.points,
                    checkIns: data.stops,
                    // Keep PNG capture inside Flutter; these redacted public
                    // coordinates remain WGS84 for the open-source basemap.
                    schematicOnly: true,
                    isDemo: data.isDemo,
                    interactive: false,
                    showControls: false,
                    fitPadding: const EdgeInsets.fromLTRB(32, 75, 32, 48),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: _Metrics(
                    distance: data.distance,
                    elapsedSeconds: data.elapsedSeconds,
                    ascent: data.ascent,
                  ),
                ),
                if (data.hideEndpoints)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(18, 0, 18, 12),
                    child: Text(
                      '已隐藏起终点附近位置，地图显示本次选择的分享路段。',
                      style: TextStyle(color: forest, fontSize: 11),
                    ),
                  ),
                for (var i = 0; i < data.stops.length; i++)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                    child: _StoryRow(point: data.stops[i], number: i + 1),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
                  child: Text(
                    data.isDemo
                        ? '迹忆 · 留下路上的喜欢\nOSM 路网示例，照片与故事为演示内容。'
                        : '迹忆 · 留下路上的喜欢',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.7,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
