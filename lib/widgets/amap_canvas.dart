import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../services/platform_bridge.dart';
import '../screens/map_settings.dart';

/// Only mounts the Android SDK after an explicit choice on this screen.
class AmapCanvas extends StatefulWidget {
  const AmapCanvas({
    super.key,
    required this.payload,
    required this.onMarkerTap,
    required this.onFallback,
    this.showControls = true,
    this.onPreviewChange,
  });

  final Map<String, Object?> payload;
  final ValueChanged<String> onMarkerTap;
  final VoidCallback onFallback;
  final bool showControls;
  final ValueChanged<String>? onPreviewChange;

  @override
  State<AmapCanvas> createState() => AmapCanvasState();
}

class AmapCanvasState extends State<AmapCanvas> {
  MethodChannel? _channel;
  bool _loading = true;
  bool _configured = false;
  bool _accepted = false;
  bool _saving = false;
  bool _prompted = false;
  String? _error;
  Timer? _loadTimer;
  bool _pendingFit = false;
  Map<String, double>? _pendingLocation;

  @override
  void initState() {
    super.initState();
    _readStatus();
  }

  Future<void> _readStatus() async {
    try {
      final status = await PlatformBridge.amapStatus();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _configured = status['configured'] == true;
        _accepted = status['accepted'] == true;
        _error = null;
      });
      if (_configured && !_accepted && !_prompted) {
        _prompted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _showConsent());
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '暂时无法打开地图，可以先查看轨迹简图。';
        });
      }
    }
  }

  Future<void> _showConsent() async {
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('启用高德地图'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '地图由高德提供。启用后，高德会按其隐私政策处理设备、网络及地图使用等信息；地图视野可能包含你的位置。私人照片与文字不会作为地图标记上传。',
              ),
              TextButton(
                onPressed: () => _openPrivacy(),
                child: const Text('阅读高德隐私政策'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('先用轨迹简图'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('同意并启用'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (accepted == true) {
      await _accept();
    } else {
      widget.onFallback();
    }
  }

  Future<void> _openPrivacy() async {
    try {
      await PlatformBridge.openUrl('https://lbs.amap.com/pages/privacy/');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('请在浏览器访问 lbs.amap.com/pages/privacy/ 查看隐私政策。'),
          ),
        );
      }
    }
  }

  Future<void> _accept() async {
    setState(() => _saving = true);
    try {
      await PlatformBridge.setAmapConsent(true);
      if (mounted) setState(() => _accepted = true);
    } catch (_) {
      if (mounted) setState(() => _error = '选择未保存，请重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _send(String method, [Object? arguments]) async {
    try {
      await _channel?.invokeMethod<void>(method, arguments);
    } catch (_) {
      if (mounted) setState(() => _error = '地图暂时没有响应，可以切换轨迹简图。');
    }
  }

  void fit() {
    if (_channel == null) {
      _pendingFit = true;
      _pendingLocation = null;
    } else {
      unawaited(_send('fit'));
    }
  }

  void locate(double latitude, double longitude) {
    final value = {'latitude': latitude, 'longitude': longitude};
    if (_channel == null) {
      _pendingLocation = value;
      _pendingFit = false;
    } else {
      unawaited(_send('locate', value));
    }
  }

  void _created(int id) {
    if (!mounted) return;
    final channel = MethodChannel('app.jiyi/amap/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'markerTap') {
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        final id = args['id'];
        if (id is String) widget.onMarkerTap(id);
      } else if (call.method == 'previewChange') {
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        if (args['id'] is String) {
          widget.onPreviewChange?.call(args['id'] as String);
        }
      } else if (call.method == 'ready') {
        _loadTimer?.cancel();
        setState(() => _error = null);
      } else if (call.method == 'error') {
        _loadTimer?.cancel();
        setState(() => _error = '地图加载失败，请检查网络，或切换轨迹简图。');
      }
    });
    unawaited(_send('update', widget.payload));
    if (_pendingLocation case final location?) {
      unawaited(_send('locate', location));
    } else if (_pendingFit) {
      unawaited(_send('fit'));
    }
    _pendingLocation = null;
    _pendingFit = false;
    _loadTimer = Timer(const Duration(seconds: 25), () {
      if (mounted) {
        setState(() => _error = '底图加载较慢，请检查网络；也可以先用轨迹简图。');
      }
    });
  }

  @override
  void didUpdateWidget(covariant AmapCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_channel != null) unawaited(_send('update', widget.payload));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (!_configured || !_accepted) {
      return ColoredBox(
        color: const Color(0xFFF1F4EE),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.map_outlined,
                    size: 36,
                    color: Color(0xFF406647),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _configured ? '用高德看沿途风景' : '暂时无法打开高德地图',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _configured
                        ? '地图由高德提供。启用后，高德会按其隐私政策处理设备、网络及地图使用等信息；地图视野可能包含你的位置。私人照片与文字不会作为地图标记上传。'
                        : '在地图配置中填写自己的 Android Key，也可以先查看轨迹简图和本地记录。',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  if (!_configured)
                    FilledButton(
                      onPressed: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const MapSettings(),
                          ),
                        );
                        if (mounted) await _readStatus();
                      },
                      child: const Text('填写地图 Key'),
                    ),
                  if (_configured) ...[
                    TextButton(
                      onPressed: () async {
                        try {
                          await PlatformBridge.openUrl(
                            'https://lbs.amap.com/pages/privacy/',
                          );
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              const SnackBar(
                                content: Text(
                                  '请在浏览器访问 lbs.amap.com/pages/privacy/ 查看隐私政策。',
                                ),
                              ),
                            );
                          }
                        }
                      },
                      child: const Text('阅读高德隐私政策'),
                    ),
                    FilledButton(
                      onPressed: _saving ? null : _accept,
                      child: Text(_saving ? '正在保存…' : '同意并启用高德地图'),
                    ),
                  ],
                  TextButton(
                    onPressed: widget.onFallback,
                    child: Text(_configured ? '暂不启用，先用轨迹简图' : '查看轨迹简图'),
                  ),
                  if (_error != null)
                    Text(_error!, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Stack(
      children: [
        PlatformViewLink(
          viewType: 'app.jiyi/amap',
          surfaceFactory: (context, controller) => AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: widget.payload['interactive'] == true
                ? {
                    Factory<OneSequenceGestureRecognizer>(
                      () => EagerGestureRecognizer(),
                    ),
                  }
                : const <Factory<OneSequenceGestureRecognizer>>{},
            hitTestBehavior: PlatformViewHitTestBehavior.opaque,
          ),
          onCreatePlatformView: (params) {
            final controller = PlatformViewsService.initExpensiveAndroidView(
              id: params.id,
              viewType: 'app.jiyi/amap',
              layoutDirection: TextDirection.ltr,
              creationParams: widget.payload,
              creationParamsCodec: const StandardMessageCodec(),
              onFocus: () => params.onFocusChanged(true),
            );
            controller.addOnPlatformViewCreatedListener(
              params.onPlatformViewCreated,
            );
            controller.addOnPlatformViewCreatedListener(_created);
            unawaited(controller.create());
            return controller;
          },
        ),
        if (widget.showControls)
          Positioned(
            right: 12,
            top: 14,
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(15),
              elevation: 2,
              child: IconButton(
                onPressed: fit,
                tooltip: '整条路线全览',
                icon: const Icon(Icons.fit_screen, color: Color(0xFF406647)),
              ),
            ),
          ),
        if (_error != null)
          Positioned(
            top: widget.showControls ? 68 : 132,
            left: 12,
            right: 12,
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, style: Theme.of(context).textTheme.bodySmall),
                    TextButton(
                      onPressed: widget.onFallback,
                      child: const Text('切换轨迹简图'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }
}
