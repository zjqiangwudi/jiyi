import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models.dart';
import 'amap_canvas.dart';
import 'map_photo_pin.dart';

const forest = Color(0xFF406647);
const clay = Color(0xFFCC643B);

Widget memoryPhoto(String? path, {BoxFit fit = BoxFit.cover}) {
  final fallback = ColoredBox(
    color: forest.withValues(alpha: .12),
    child: const Center(child: Icon(Icons.landscape_outlined, color: forest)),
  );
  if (path == null || path.isEmpty) return fallback;
  if (path.startsWith('assets/')) {
    return Image.asset(path, fit: fit, errorBuilder: (_, _, _) => fallback);
  }
  return Image.file(File(path), fit: fit, errorBuilder: (_, _, _) => fallback);
}

List<List<LatLng>> routeSegments(
  List<GeoSample> points, {
  bool reference = false,
}) {
  if (!reference) {
    return acceptedTrackSegments(
      points,
    ).map((s) => s.map((p) => p.latLng).toList()).toList();
  }
  final result = <List<LatLng>>[];
  int? lastSegment;
  for (final point in points.where((p) => p.valid)) {
    if (lastSegment != point.segment || result.isEmpty) result.add([]);
    result.last.add(point.latLng);
    lastSegment = point.segment;
  }
  return result;
}

class MemoryMap extends StatefulWidget {
  final List<GeoSample> points;
  final List<GeoSample> referencePoints;
  final List<CheckIn> checkIns;
  final GeoSample? currentLocation;
  final ValueChanged<CheckIn>? onSelect;
  final String? selectedId;
  final bool isDemo;
  final EdgeInsets fitPadding;
  final bool interactive;
  final bool showControls;
  final bool attribution;
  final bool schematicOnly;
  const MemoryMap({
    super.key,
    this.points = const [],
    this.referencePoints = const [],
    this.checkIns = const [],
    this.currentLocation,
    this.onSelect,
    this.selectedId,
    this.isDemo = false,
    this.fitPadding = const EdgeInsets.fromLTRB(40, 90, 40, 70),
    this.interactive = true,
    this.showControls = true,
    this.attribution = true,
    this.schematicOnly = false,
  });

  @override
  State<MemoryMap> createState() => MemoryMapState();
}

class MemoryMapState extends State<MemoryMap> {
  final MapController controller = MapController();
  bool _ready = false;
  bool _schematic = false;
  final _nativeKey = GlobalKey<AmapCanvasState>();
  bool _showPhotos = true;
  String? _focusedId;
  int? _scrubStart;
  List<CheckIn> get _stops =>
      widget.checkIns.where((p) => p.location?.valid ?? false).toList()
        ..sort((a, b) {
          final order = a.createdAt.compareTo(b.createdAt);
          return order != 0 ? order : a.id.compareTo(b.id);
        });
  void _focus(CheckIn stop, {bool haptic = true}) {
    if (_focusedId == stop.id && !_showPhotos) return;
    setState(() {
      _showPhotos = false;
      _focusedId = stop.id;
    });
    if (haptic) HapticFeedback.selectionClick();
    if (_ready &&
        !controller.camera.visibleBounds.contains(stop.location!.latLng)) {
      controller.move(stop.location!.latLng, controller.camera.zoom);
    }
  }

  Widget _withPhotoControl(Widget map) => Stack(
    children: [
      Positioned.fill(child: map),
      if (widget.interactive && _stops.isNotEmpty)
        Positioned(
          right: 12,
          top: widget.showControls ? 72 : 130,
          child: Material(
            color: Theme.of(context).colorScheme.surface,
            elevation: 2,
            borderRadius: BorderRadius.circular(15),
            child: IconButton(
              tooltip: _showPhotos ? '收起照片，显示圆点' : '显示全部照片',
              icon: Icon(
                _showPhotos
                    ? Icons.blur_circular
                    : Icons.photo_library_outlined,
                color: forest,
              ),
              onPressed: () {
                setState(() {
                  _showPhotos = !_showPhotos;
                  _focusedId = null;
                });
                if (!_showPhotos) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(
                      content: Text('点圆点展开照片；长按后上下滑动切换，松手保留。'),
                      duration: Duration(seconds: 3),
                    ),
                  );
                }
              },
            ),
          ),
        ),
    ],
  );
  bool get _native =>
      Platform.isAndroid && !widget.schematicOnly && !_schematic;

  List<LatLng> get _allPoints => [
    ...acceptedTrackSegments(
      widget.points,
    ).expand((p) => p).map((p) => p.latLng),
    ...widget.referencePoints.where((p) => p.valid).map((p) => p.latLng),
    ...widget.checkIns
        .where((p) => p.location?.valid ?? false)
        .map((p) => p.location!.latLng),
  ];

  void fit() {
    if (_native) {
      _nativeKey.currentState?.fit();
      return;
    }
    if (!_ready) return;
    final points = _allPoints;
    if (points.length >= 2) {
      controller.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(points),
          padding: widget.fitPadding,
          maxZoom: 16,
        ),
      );
    } else if (points.isNotEmpty) {
      controller.move(points.first, 15);
    } else if (widget.currentLocation != null) {
      controller.move(widget.currentLocation!.latLng, 15);
    }
  }

  void locate(GeoSample position) {
    if (_native) {
      _nativeKey.currentState?.locate(position.latitude, position.longitude);
      return;
    }
    if (_ready) controller.move(position.latLng, 15);
  }

  @override
  void didUpdateWidget(covariant MemoryMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_focusedId != null && !_stops.any((s) => s.id == _focusedId)) {
      _focusedId = null;
      _scrubStart = null;
    }
    if (oldWidget.isDemo != widget.isDemo ||
        (oldWidget.points.isEmpty && widget.points.isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => fit());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_native) {
      return _withPhotoControl(
        AmapCanvas(
          key: _nativeKey,
          payload: {
            'points': [
              for (final (index, segment) in acceptedTrackSegments(
                widget.points,
              ).indexed)
                for (final p in segment)
                  {
                    'latitude': p.latitude,
                    'longitude': p.longitude,
                    'segment': index,
                  },
            ],
            'referencePoints': [
              for (final p in widget.referencePoints.where((p) => p.valid))
                {
                  'latitude': p.latitude,
                  'longitude': p.longitude,
                  'segment': p.segment,
                },
            ],
            'checkIns': [
              for (final (i, p) in _stops.indexed)
                {
                  'id': p.id,
                  'title': p.title,
                  'photoPath': p.allPhotoPaths.firstOrNull,
                  'latitude': p.location!.latitude,
                  'longitude': p.location!.longitude,
                  'number': i + 1,
                },
            ],
            'currentLocation': widget.currentLocation == null || widget.isDemo
                ? null
                : {
                    'latitude': widget.currentLocation!.latitude,
                    'longitude': widget.currentLocation!.longitude,
                  },
            'selectedId': widget.selectedId,
            'showPhotos': _showPhotos,
            'focusedStopId': _focusedId,
            'interactive': widget.interactive,
            'fitPadding': {
              'left': widget.fitPadding.left,
              'top': widget.fitPadding.top,
              'right': widget.fitPadding.right,
              'bottom': widget.fitPadding.bottom,
            },
          },
          showControls: widget.showControls,
          onPreviewChange: (id) {
            if (_stops.any((s) => s.id == id)) {
              setState(() {
                _showPhotos = false;
                _focusedId = id;
              });
            }
          },
          onMarkerTap: (id) {
            for (final checkIn in widget.checkIns) {
              if (checkIn.id == id) {
                widget.onSelect?.call(checkIn);
                break;
              }
            }
          },
          onFallback: () => setState(() {
            _schematic = true;
            _ready = false;
          }),
        ),
      );
    }
    final paper = Theme.of(context).colorScheme.surface;
    final segments = routeSegments(widget.points);
    final referenceSegments = routeSegments(
      widget.referencePoints,
      reference: true,
    );
    final points = _allPoints;
    final markers = <Marker>[];
    final locatedStops = _stops;
    for (var i = 0; i < locatedStops.length; i++) {
      final stop = locatedStops[i];
      final expanded = _showPhotos || _focusedId == stop.id;
      markers.add(
        Marker(
          point: stop.location!.latLng,
          width: expanded ? 64 : 48,
          height: expanded ? 74 : 48,
          alignment: expanded ? Alignment.topCenter : Alignment.center,
          child: MapPhotoPin(
            key: ValueKey(stop.id),
            stop: stop,
            number: i + 1,
            expanded: expanded,
            selected: _focusedId == stop.id || stop.id == widget.selectedId,
            onTap: !widget.interactive
                ? null
                : () {
                    if (!expanded) {
                      _focus(stop);
                    } else {
                      widget.onSelect?.call(stop);
                    }
                  },
            onScrubStart: !widget.interactive
                ? null
                : () {
                    _scrubStart = i;
                    _focus(stop, haptic: false);
                    HapticFeedback.mediumImpact();
                  },
            onScrubMove: !widget.interactive
                ? null
                : (deltaY) {
                    final origin = _scrubStart;
                    if (origin == null) return;
                    final index = photoScrubIndex(
                      origin,
                      deltaY,
                      locatedStops.length,
                    );
                    if (index >= 0) _focus(locatedStops[index]);
                  },
            onScrubEnd: () => _scrubStart = null,
          ),
        ),
      );
    }
    final valid = acceptedTrackSegments(
      widget.points,
    ).expand((p) => p).toList();
    if (valid.isNotEmpty) {
      for (final endpoint in [
        (valid.first.latLng, '起', forest),
        (valid.last.latLng, '终', clay),
      ]) {
        markers.add(
          Marker(
            point: endpoint.$1,
            width: 30,
            height: 30,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: endpoint.$3,
                shape: BoxShape.circle,
                border: Border.all(color: paper, width: 2),
              ),
              child: Text(
                endpoint.$2,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        );
      }
    }
    if (widget.currentLocation != null && !widget.isDemo) {
      markers.add(
        Marker(
          point: widget.currentLocation!.latLng,
          width: 22,
          height: 22,
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF4B80C5),
              border: Border.all(color: paper, width: 3),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x554B80C5),
                  blurRadius: 5,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
        ),
      );
    }
    final reference = widget.referencePoints.where((p) => p.valid).toList();
    if (reference.isNotEmpty) {
      final closed = HikeRecord.between(reference.first, reference.last) < 5;
      for (final endpoint
          in closed
              ? [(reference.first.latLng, '起终')]
              : [
                  (reference.first.latLng, '出发'),
                  (reference.last.latLng, '目标'),
                ]) {
        markers.add(
          Marker(
            point: endpoint.$1,
            width: 42,
            height: 28,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFF4B80C5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: paper, width: 2),
              ),
              child: Text(
                endpoint.$2,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        );
      }
      for (final segment in referenceSegments.where((s) => s.length > 2)) {
        final stride = math.max(1, segment.length ~/ 3);
        for (var i = stride; i < segment.length - 1; i += stride) {
          final a = segment[i], b = segment[i + 1];
          final bearing = math.atan2(
            (b.longitude - a.longitude) * math.cos(a.latitude * math.pi / 180),
            b.latitude - a.latitude,
          );
          markers.add(
            Marker(
              point: a,
              width: 24,
              height: 24,
              child: Transform.rotate(
                angle: bearing,
                child: const Icon(
                  Icons.navigation,
                  size: 22,
                  color: Color(0xFF4B80C5),
                ),
              ),
            ),
          );
        }
      }
    }
    return _withPhotoControl(
      Stack(
        children: [
          FlutterMap(
            mapController: controller,
            options: MapOptions(
              initialCenter: points.isEmpty
                  ? widget.currentLocation?.latLng ??
                        const LatLng(30.219, 120.106)
                  : points.first,
              initialZoom: 14,
              minZoom: widget.isDemo ? 13.5 : 3,
              maxZoom: 18,
              backgroundColor: Theme.of(
                context,
              ).colorScheme.surfaceContainerLow,
              interactionOptions: InteractionOptions(
                flags: widget.interactive
                    ? InteractiveFlag.all & ~InteractiveFlag.rotate
                    : InteractiveFlag.none,
              ),
              onMapReady: () {
                _ready = true;
                WidgetsBinding.instance.addPostFrameCallback((_) => fit());
              },
            ),
            children: [
              PolylineLayer(
                polylines: referenceSegments
                    .where((p) => p.length > 1)
                    .map(
                      (p) => Polyline(
                        points: p,
                        color: const Color(0xFF4B80C5),
                        strokeWidth: 4,
                        pattern: StrokePattern.dashed(segments: const [9, 6]),
                        borderColor: paper,
                        borderStrokeWidth: 1,
                      ),
                    )
                    .toList(),
              ),
              PolylineLayer(
                polylines: segments
                    .where((p) => p.length > 1)
                    .map(
                      (p) => Polyline(
                        points: p,
                        color: clay,
                        strokeWidth: 4,
                        borderColor: paper,
                        borderStrokeWidth: 2,
                      ),
                    )
                    .toList(),
              ),
              MarkerLayer(markers: markers),
            ],
          ),
          if (_schematic && !widget.schematicOnly && Platform.isAndroid)
            Positioned(
              left: 12,
              top: widget.showControls ? 14 : 132,
              child: FilledButton.tonal(
                onPressed: () => setState(() => _schematic = false),
                child: const Text('使用高德'),
              ),
            ),
          if (widget.showControls)
            Positioned(
              right: 12,
              top: 14,
              child: Material(
                color: paper,
                borderRadius: BorderRadius.circular(15),
                elevation: 2,
                child: IconButton(
                  onPressed: fit,
                  tooltip: '整条路线全览',
                  icon: const Icon(Icons.fit_screen, color: forest),
                ),
              ),
            ),
          if (widget.attribution)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Material(
                color: paper.withValues(alpha: .94),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                  child: Text(
                    '离线轨迹简图 · 不含道路与地形底图',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 9, color: Color(0xFF69776D)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
}
