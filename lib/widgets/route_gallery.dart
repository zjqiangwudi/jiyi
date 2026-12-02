import '../services/formatting.dart';
import 'package:flutter/material.dart';
import '../models.dart';
import '../services/route_follow.dart';
import 'memory_map.dart';
import 'story_gallery.dart' show StoryLayout;
import '../services/gallery_preferences.dart';
import 'adaptive_page_view.dart';

class RouteGalleryItem {
  const RouteGalleryItem({
    required this.route,
    required this.stops,
    required this.onOpen,
    this.author,
    this.distance,
    this.ascent,
    this.publishedAt,
    this.status,
    this.compactStatus,
    this.actions = const [],
    this.menu,
  });
  final HikeRecord route;
  final List<CheckIn> stops;
  final VoidCallback onOpen;
  final String? author;
  final double? distance;
  final double? ascent;
  final DateTime? publishedAt;
  final Widget? status;
  final String? compactStatus;
  final List<Widget> actions;
  final Widget? menu;
}

/// Shared photo-led presentation for private records and published snapshots.
class RouteGallery extends StatefulWidget {
  const RouteGallery({
    super.key,
    required this.items,
    this.preferences,
    this.preferenceKey = 'routes',
  });
  final List<RouteGalleryItem> items;
  final GalleryPreferences? preferences;
  final String preferenceKey;
  @override
  State<RouteGallery> createState() => _RouteGalleryState();
}

class _RouteGalleryState extends State<RouteGallery> {
  StoryLayout _fallback = StoryLayout.single;
  StoryLayout get _layout => StoryLayout.values.firstWhere(
    (v) =>
        v.name ==
        widget.preferences?.layout(widget.preferenceKey, _fallback.name),
    orElse: () => _fallback,
  );
  @override
  void initState() {
    super.initState();
    widget.preferences?.addListener(_preferencesChanged);
  }

  void _preferencesChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _select(StoryLayout value) async {
    final previousPage = _index;
    setState(() => _fallback = value);
    if (value == StoryLayout.cards) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients && widget.items.isNotEmpty) {
          _pages.jumpToPage(previousPage.clamp(0, widget.items.length - 1));
        }
      });
    }
    try {
      await widget.preferences?.setLayout(widget.preferenceKey, value.name);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('本次布局已保留，暂时未能保存到设备。')));
      }
    }
  }

  final _pages = PageController(viewportFraction: .92);
  int _index = 0;
  @override
  void dispose() {
    widget.preferences?.removeListener(_preferencesChanged);
    _pages.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant RouteGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences != widget.preferences) {
      oldWidget.preferences?.removeListener(_preferencesChanged);
      widget.preferences?.addListener(_preferencesChanged);
    }
    if (_index >= widget.items.length) {
      _index = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(0);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 6,
        children: [
          for (final (mode, label) in [
            (StoryLayout.single, '单列'),
            (StoryLayout.grid, '双列'),
            (StoryLayout.cards, '卡片'),
          ])
            ChoiceChip(
              label: Text(label),
              selected: _layout == mode,
              onSelected: (_) => _select(mode),
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (widget.items.isEmpty)
        const Padding(padding: EdgeInsets.all(20), child: Text('没有找到匹配的路线。'))
      else if (_layout == StoryLayout.cards)
        AdaptivePageView(
          key: ValueKey(widget.items.map((e) => e.route.id).join('|')),
          controller: _pages,
          onPageChanged: (i) => setState(() => _index = i),
          itemCount: widget.items.length,
          itemBuilder: (_, index) => Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _card(widget.items[index], false),
          ),
        )
      else if (_layout == StoryLayout.grid)
        LayoutBuilder(
          builder: (context, constraints) {
            final width = (constraints.maxWidth - 12) / 2;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final item in widget.items)
                  SizedBox(width: width, child: _card(item, true)),
              ],
            );
          },
        )
      else
        for (final item in widget.items)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: _card(item, false),
          ),
      if (_layout == StoryLayout.cards && widget.items.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '左右滑动 · ${_index + 1} / ${widget.items.length}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xFF69776D)),
          ),
        ),
    ],
  );

  Widget _card(RouteGalleryItem item, bool compact) {
    final r = item.route, stops = item.stops;
    final cover =
        stops
            .where(
              (s) => s.id == r.coverCheckInId && s.allPhotoPaths.isNotEmpty,
            )
            .firstOrNull ??
        stops.where((s) => s.allPhotoPaths.isNotEmpty).firstOrNull;
    final photos = stops.fold<int>(0, (n, s) => n + s.allPhotoPaths.length);
    final metadata = [
      '${((item.distance ?? r.distanceMeters) / 1000).toStringAsFixed(2)} km',
      if (r.elapsedSeconds > 0) durationClock(r.elapsedSeconds),
      if ((item.ascent ?? r.ascentMeters) != null)
        '爬升 ${(item.ascent ?? r.ascentMeters)!.round()} m',
      '${stops.length} 个瞬间',
      '$photos 张照片',
      RouteFollowService.canLoop(r) ? '环线' : '点到点／往返',
      if (r.difficulty.isNotEmpty) r.difficulty,
      if (r.terrain.isNotEmpty) r.terrain,
    ];
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: item.onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: compact ? .9 : 1.8,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  memoryPhoto(cover?.allPhotoPaths.firstOrNull),
                  if (cover == null)
                    const Center(
                      child: Icon(
                        Icons.route_outlined,
                        size: 44,
                        color: Color(0xFF406647),
                      ),
                    ),
                  if (r.isActive)
                    const Positioned(
                      top: 10,
                      left: 10,
                      child: Chip(label: Text('记录中')),
                    ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.all(compact ? 11 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 16 : 21,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 7),
                  if (!compact && r.description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        r.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, height: 1.5),
                      ),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 5,
                    children: [
                      for (final label in compact ? metadata.take(2) : metadata)
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.6,
                            color: Color(0xFF406647),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    item.author == null
                        ? '${r.startedAt.year}/${r.startedAt.month}/${r.startedAt.day}'
                        : '${item.author}${item.publishedAt == null ? '' : ' · ${item.publishedAt!.year}/${item.publishedAt!.month}/${item.publishedAt!.day}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF69776D),
                    ),
                  ),
                  if (!compact && item.status != null) item.status!,
                  if (compact && item.compactStatus != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        item.compactStatus!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          color: Color(0xFF69776D),
                        ),
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              alignment: Alignment.centerLeft,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 12,
                              ),
                            ),
                            onPressed: item.onOpen,
                            child: Text(
                              compact ? '详情' : '看看完整路线与沿途故事 →',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      ),
                      if (item.menu != null)
                        SizedBox(width: 48, height: 48, child: item.menu!),
                      if (compact && item.actions.isNotEmpty)
                        PopupMenuButton<int>(
                          tooltip: '更多路线操作',
                          icon: const Icon(Icons.more_horiz),
                          onSelected: (index) {
                            final action = item.actions[index];
                            if (action is IconButton) action.onPressed?.call();
                            if (action is TextButton) action.onPressed?.call();
                          },
                          itemBuilder: (_) => [
                            for (final (index, action) in item.actions.indexed)
                              PopupMenuItem(
                                value: index,
                                enabled: action is IconButton
                                    ? action.onPressed != null
                                    : action is TextButton &&
                                          action.onPressed != null,
                                child: action is IconButton
                                    ? Text(action.tooltip ?? '操作')
                                    : action is TextButton
                                    ? action.child!
                                    : const Text('查看详情'),
                              ),
                          ],
                        ),
                    ],
                  ),
                  if (!compact && item.actions.isNotEmpty)
                    Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: item.actions,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
