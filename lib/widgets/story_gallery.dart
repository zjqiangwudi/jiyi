import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models.dart';
import '../services/gallery_preferences.dart';
import 'adaptive_page_view.dart';

const _forest = Color(0xFF406647);

enum StoryLayout { single, grid, cards }

/// The same original check-in objects back every layout and the image viewer.
class StoryGallery extends StatefulWidget {
  const StoryGallery({
    super.key,
    required this.stops,
    this.onSelect,
    this.originalLoader,
    this.initialLayout = StoryLayout.single,
    this.onOpen,
    this.preferences,
    this.preferenceKey = 'stories',
  });

  final List<CheckIn> stops;
  final Future<void> Function(CheckIn)? onOpen;
  final ValueChanged<CheckIn>? onSelect;
  final Future<String?> Function(CheckIn)? originalLoader;
  final StoryLayout initialLayout;
  final GalleryPreferences? preferences;
  final String preferenceKey;

  @override
  State<StoryGallery> createState() => _StoryGalleryState();
}

class _StoryGalleryState extends State<StoryGallery> {
  late StoryLayout _fallback = widget.initialLayout;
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
    final previousPage = _cardIndex;
    setState(() => _fallback = value);
    if (value == StoryLayout.cards) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _cards.hasClients && widget.stops.isNotEmpty) {
          _cards.jumpToPage(previousPage.clamp(0, widget.stops.length - 1));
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

  final _cards = PageController(viewportFraction: .86);
  int _cardIndex = 0;

  @override
  void didUpdateWidget(covariant StoryGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences != widget.preferences) {
      oldWidget.preferences?.removeListener(_preferencesChanged);
      widget.preferences?.addListener(_preferencesChanged);
    }
    if (_cardIndex >= widget.stops.length) {
      _cardIndex = 0;
      if (_cards.hasClients) _cards.jumpToPage(0);
    }
  }

  Future<void> _open(int index) async {
    if (widget.onOpen != null) {
      await widget.onOpen!(widget.stops[index]);
      return;
    }
    widget.onSelect?.call(widget.stops[index]);
    await openStoryViewer(
      context,
      widget.stops,
      initialIndex: index,
      onSelect: widget.onSelect,
      originalLoader: widget.originalLoader,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.stops.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Text('沿途的照片和故事会出现在这里。'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Text(
              '${widget.stops.length} 个沿途瞬间',
              style: const TextStyle(fontSize: 12, color: Color(0xFF69776D)),
            ),
            SegmentedButton<StoryLayout>(
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                ),
                textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
              ),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: StoryLayout.single, label: Text('单列')),
                ButtonSegment(value: StoryLayout.grid, label: Text('双列')),
                ButtonSegment(value: StoryLayout.cards, label: Text('卡片')),
              ],
              selected: {_layout},
              onSelectionChanged: (selection) => _select(selection.single),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_layout == StoryLayout.single)
          Column(
            key: const ValueKey('story-layout-single'),
            children: [
              for (var i = 0; i < widget.stops.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: _StoryCard(
                    stop: widget.stops[i],
                    index: i,
                    onTap: () => _open(i),
                    imageHeight: 225,
                    noteLines: 3,
                  ),
                ),
            ],
          )
        else if (_layout == StoryLayout.grid)
          GridView.builder(
            key: const ValueKey('story-layout-grid'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: widget.stops.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: 235,
            ),
            itemBuilder: (context, i) => _StoryCard(
              stop: widget.stops[i],
              index: i,
              onTap: () => _open(i),
              imageHeight: 150,
              noteLines: 1,
              compact: true,
            ),
          )
        else
          Column(
            key: const ValueKey('story-layout-cards'),
            children: [
              AdaptivePageView(
                key: const ValueKey('story-card-pages'),
                controller: _cards,
                padEnds: false,
                itemCount: widget.stops.length,
                onPageChanged: (i) => setState(() => _cardIndex = i),
                itemBuilder: (context, i) => AnimatedBuilder(
                  animation: _cards,
                  builder: (context, child) {
                    final page =
                        _cards.hasClients &&
                            _cards.position.hasContentDimensions
                        ? _cards.page ?? 0
                        : _cardIndex.toDouble();
                    final distance = (i - page).clamp(-1.0, 1.0);
                    return Transform.translate(
                      offset: Offset(0, distance.abs() * 12),
                      child: Transform.rotate(
                        angle: distance * .025,
                        child: Transform.scale(
                          scale: 1 - distance.abs() * .045,
                          alignment: Alignment.centerLeft,
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(right: 14, bottom: 16),
                    child: _StoryCard(
                      stop: widget.stops[i],
                      index: i,
                      onTap: () => _open(i),
                      imageHeight: 245,
                      noteLines: 2,
                    ),
                  ),
                ),
              ),
              Text(
                '${_cardIndex + 1} / ${widget.stops.length} · 左右滑动，点开看完整图片',
                style: const TextStyle(fontSize: 11, color: Color(0xFF69776D)),
              ),
            ],
          ),
      ],
    );
  }

  @override
  void dispose() {
    widget.preferences?.removeListener(_preferencesChanged);
    _cards.dispose();
    super.dispose();
  }
}

class _StoryCard extends StatelessWidget {
  const _StoryCard({
    required this.stop,
    required this.index,
    required this.onTap,
    required this.imageHeight,
    required this.noteLines,
    this.compact = false,
  });

  final CheckIn stop;
  final int index;
  final VoidCallback onTap;
  final double imageHeight;
  final int noteLines;
  final bool compact;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: ValueKey('story-card-${stop.id}'),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: imageHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _StoryImage(
                  path: stop.allPhotoPaths.firstOrNull,
                  fit: BoxFit.cover,
                ),
                if (stop.allPhotoPaths.length > 1)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .55),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          '${stop.allPhotoPaths.length} 张',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 10,
                  top: 10,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .94),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(fontSize: 11, color: _forest),
                      ),
                    ),
                  ),
                ),
                if (!compact)
                  const Positioned(
                    bottom: 10,
                    right: 10,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0x88000000),
                        borderRadius: BorderRadius.all(Radius.circular(10)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(5),
                        child: Icon(
                          Icons.open_in_full,
                          size: 15,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.all(compact ? 10 : 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stop.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 13 : 16,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF21362A),
                  ),
                ),
                if (stop.note.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    stop.note,
                    maxLines: noteLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 11 : 12,
                      height: 1.5,
                      color: const Color(0xFF69776D),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Opens the full stored image, without thumbnail resizing or cover cropping.
Future<void> openStoryViewer(
  BuildContext context,
  List<CheckIn> stops, {
  int initialIndex = 0,
  ValueChanged<CheckIn>? onSelect,
  Future<String?> Function(CheckIn)? originalLoader,
}) async {
  if (stops.isEmpty) return;
  final pages = <CheckIn>[];
  final originals = <CheckIn>[];
  final starts = <int>[];
  for (final stop in stops) {
    starts.add(pages.length);
    final photos = stop.allPhotoPaths;
    if (photos.length < 2) {
      pages.add(stop);
      originals.add(stop);
    } else {
      for (final (photoIndex, photo) in photos.indexed) {
        pages.add(
          CheckIn(
            id: '${stop.id}:photo:$photoIndex',
            title: stop.title,
            note: stop.note,
            photoPath: photo,
            location: stop.location,
            createdAt: stop.createdAt,
            routeId: stop.routeId,
            isDemo: stop.isDemo,
          ),
        );
        originals.add(stop);
      }
    }
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _StoryViewer(
        stops: List.unmodifiable(pages),
        initialIndex: starts[initialIndex.clamp(0, stops.length - 1)],
        onSelect: onSelect == null
            ? null
            : (page) => onSelect(originals[pages.indexOf(page)]),
        originalLoader: originalLoader == null
            ? null
            : (page) {
                final original = originals[pages.indexOf(page)];
                return original.allPhotoPaths.length > 1
                    ? Future.value(page.photoPath)
                    : originalLoader(original);
              },
      ),
    ),
  );
}

class _StoryViewer extends StatefulWidget {
  const _StoryViewer({
    required this.stops,
    required this.initialIndex,
    this.onSelect,
    this.originalLoader,
  });
  final List<CheckIn> stops;
  final int initialIndex;
  final ValueChanged<CheckIn>? onSelect;
  final Future<String?> Function(CheckIn)? originalLoader;

  @override
  State<_StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<_StoryViewer> {
  late int _index = widget.initialIndex;
  late final _pages = PageController(initialPage: _index);
  bool _zoomed = false;
  final _originals = <String, String>{};
  final _loading = <String>{};
  final _failed = <String>{};

  @override
  void initState() {
    super.initState();
    _loadOriginal(_index);
  }

  Future<void> _loadOriginal(int index) async {
    final loader = widget.originalLoader;
    final stop = widget.stops[index];
    if (loader == null ||
        _originals.containsKey(stop.id) ||
        _loading.contains(stop.id)) {
      return;
    }
    _loading.add(stop.id);
    try {
      final path = await loader(stop);
      if (!mounted) return;
      setState(() {
        if (path != null && path.isNotEmpty) {
          _originals[stop.id] = path;
        } else {
          _failed.add(stop.id);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _failed.add(stop.id));
    } finally {
      if (mounted) setState(() => _loading.remove(stop.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final stop = widget.stops[_index];
    final location = stop.location;
    final time = stop.createdAt.toLocal();
    final date =
        '${time.year}年${time.month}月${time.day}日 '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    return Scaffold(
      backgroundColor: const Color(0xFF101B14),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101B14),
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: '关闭图片',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          '${_index + 1} / ${widget.stops.length}',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                _loading.contains(stop.id)
                    ? '正在读取完整图片…'
                    : _zoomed
                    ? '双击还原'
                    : '双指缩放 · 左右滑动',
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, size) => Column(
            children: [
              Expanded(
                child: PageView.builder(
                  key: const ValueKey('story-photo-pages'),
                  controller: _pages,
                  physics: _zoomed
                      ? const NeverScrollableScrollPhysics()
                      : const PageScrollPhysics(),
                  itemCount: widget.stops.length,
                  onPageChanged: (index) {
                    setState(() {
                      _index = index;
                      _zoomed = false;
                    });
                    widget.onSelect?.call(widget.stops[index]);
                    _loadOriginal(index);
                  },
                  itemBuilder: (context, index) => _ZoomableStoryImage(
                    key: ValueKey(widget.stops[index].id),
                    path:
                        _originals[widget.stops[index].id] ??
                        widget.stops[index].photoPath,
                    active: index == _index,
                    onZoom: (zoomed) {
                      if (_index == index && _zoomed != zoomed) {
                        setState(() => _zoomed = zoomed);
                      }
                    },
                  ),
                ),
              ),
              SizedBox(
                height: math.max(155, math.min(250, size.maxHeight * .38)),
                child: ColoredBox(
                  color: const Color(0xFF19271E),
                  child: SingleChildScrollView(
                    key: ValueKey('story-information-${stop.id}'),
                    padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
                    child: SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            stop.title,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          if (_failed.contains(stop.id))
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                '当前显示预览，完整图片暂时无法获取。',
                                style: TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          const SizedBox(height: 9),
                          if (stop.note.isNotEmpty) ...[
                            Text(
                              stop.note,
                              style: const TextStyle(
                                color: Color(0xFFE3EAE2),
                                height: 1.7,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                          Text(
                            stop.createdAt.year <= 1970 ? '作者未分享具体时间' : date,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            location?.valid == true
                                ? '经度 ${location!.longitude.toStringAsFixed(6)} · 纬度 ${location.latitude.toStringAsFixed(6)}\n'
                                      '海拔 ${location.altitude == null ? '未获取' : '${location.altitude!.toStringAsFixed(0)} m'}'
                                      '${location.accuracy == null ? '' : ' · 定位精度约 ${location.accuracy!.toStringAsFixed(0)} m'}'
                                : '这条记录尚未附加位置',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11,
                              height: 1.7,
                            ),
                          ),
                          if (stop.isDemo)
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: Text(
                                '示例照片与故事',
                                style: TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }
}

class _ZoomableStoryImage extends StatefulWidget {
  const _ZoomableStoryImage({
    super.key,
    required this.path,
    required this.active,
    required this.onZoom,
  });
  final String? path;
  final bool active;
  final ValueChanged<bool> onZoom;

  @override
  State<_ZoomableStoryImage> createState() => _ZoomableStoryImageState();
}

class _ZoomableStoryImageState extends State<_ZoomableStoryImage> {
  final _transform = TransformationController();
  bool _zoomed = false;

  void _changed() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.02;
    if (_zoomed != zoomed) {
      setState(() => _zoomed = zoomed);
      widget.onZoom(zoomed);
    }
  }

  @override
  void initState() {
    super.initState();
    _transform.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant _ZoomableStoryImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _transform.value = Matrix4.identity();
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTap: () {
      _transform.value = _zoomed
          ? Matrix4.identity()
          : Matrix4.diagonal3Values(2.5, 2.5, 1);
    },
    child: InteractiveViewer(
      transformationController: _transform,
      minScale: 1,
      maxScale: 6,
      panEnabled: _zoomed,
      alignment: Alignment.center,
      child: SizedBox.expand(
        child: _StoryImage(path: widget.path, fit: BoxFit.contain),
      ),
    ),
  );

  @override
  void dispose() {
    _transform.removeListener(_changed);
    _transform.dispose();
    super.dispose();
  }
}

class _StoryImage extends StatelessWidget {
  const _StoryImage({required this.path, required this.fit});
  final String? path;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: _forest.withValues(alpha: .12),
      child: const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.landscape_outlined,
                color: Color(0xFF8FA88C),
                size: 32,
              ),
              SizedBox(height: 8),
              Text(
                '照片暂时无法打开',
                style: TextStyle(fontSize: 11, color: Color(0xFF8FA88C)),
              ),
            ],
          ),
        ),
      ),
    );
    final source = path;
    if (source == null || source.isEmpty) {
      return ColoredBox(
        color: _forest.withValues(alpha: .12),
        child: const Center(
          child: Icon(Icons.notes_outlined, size: 32, color: Color(0xFF8FA88C)),
        ),
      );
    }
    if (source.startsWith('assets/')) {
      return Image.asset(source, fit: fit, errorBuilder: (_, _, _) => fallback);
    }
    final uri = Uri.tryParse(source);
    if (uri != null && ['https', 'http'].contains(uri.scheme)) {
      return Image.network(
        source,
        fit: fit,
        errorBuilder: (_, _, _) => fallback,
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : const Center(child: CircularProgressIndicator()),
      );
    }
    return Image.file(
      File(source),
      fit: fit,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
