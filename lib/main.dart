import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_controller.dart';
import 'services/formatting.dart';
import 'screens/map_settings.dart';
import 'widgets/location_status_strip.dart';
import 'services/platform_bridge.dart';
import 'models.dart';
import 'repository.dart';
import 'screens/checkin_editor.dart';
import 'screens/computer_settings.dart';
import 'screens/account_gate.dart';
import 'screens/favorites_library.dart';
import 'screens/backup_manager.dart';
import 'screens/publication_manager.dart';
import 'screens/route_detail.dart';
import 'screens/discover_page.dart';
import 'widgets/story_gallery.dart';
import 'widgets/hike_title_dialog.dart';
import 'widgets/hold_to_finish_button.dart';
import 'widgets/record_visibility.dart';
import 'widgets/route_gallery.dart';
import 'widgets/account_sync_banner.dart';
import 'screens/records_library.dart';
import 'screens/desktop_widgets.dart';
import 'services/desktop_widget_bridge.dart';
import 'services/offline_route_store.dart';
import 'services/discover_entry.dart';
import 'services/route_follow.dart';
import 'services/route_recommendations.dart';
import 'services/follow_feedback.dart';
import 'widgets/memory_map.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFFF8FAF6),
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
  runApp(JiyiApp(controller: AppController(JiyiRepository())));
}

class JiyiApp extends StatelessWidget {
  final AppController controller;
  const JiyiApp({super.key, required this.controller});
  static ThemeData get theme => ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: const Color(0xFFF8FAF6),
    colorScheme: ColorScheme.fromSeed(
      seedColor: forest,
      brightness: Brightness.light,
      surface: const Color(0xFFFAFCF8),
      primary: forest,
    ),
    appBarTheme: const AppBarTheme(
      centerTitle: false,
      scrolledUnderElevation: 0,
      backgroundColor: Color(0xFFFAFCF8),
    ),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontSize: 27,
        fontWeight: FontWeight.w700,
        color: Color(0xFF21362A),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFFF0F4ED),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Colors.white,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(23)),
    ),
  );
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '迹忆',
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: JiyiApp.theme,
    home: DemoShell(controller: controller),
  );
}

void showMessage(BuildContext context, Object message) {
  final text = message is PlatformException
      ? message.message ?? message.code
      : message.toString().replaceFirst('Bad state: ', '');
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
  );
}

String dateLabel(DateTime date) {
  final local = date.toLocal();
  return '${local.month}月${local.day}日 ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

String durationLabel(int seconds) => durationClock(seconds);

class DemoShell extends StatefulWidget {
  final AppController controller;
  const DemoShell({super.key, required this.controller});
  @override
  State<DemoShell> createState() => _DemoShellState();
}

class _DemoShellState extends State<DemoShell> with WidgetsBindingObserver {
  bool _consumingWidget = false;
  String? _lastWidgetAction;
  int _index = 0;
  bool _offeredRecovered = false;
  String? _shownActive;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeWidgets());
  }

  Future<void> _initializeWidgets() async {
    await widget.controller.initialize();
    if (mounted) {
      if (!widget.controller.signedIn) setState(() => _index = 1);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _consumeWidgetAction(),
      );
    }
  }

  Future<void> _consumeWidgetAction() async {
    final c = widget.controller;
    if (_consumingWidget || !mounted || !c.ready) return;
    _consumingWidget = true;
    var handled = false;
    try {
      final action = await DesktopWidgetBridge.takeAction();
      if (action == null || !mounted || action.id == _lastWidgetAction) return;
      _lastWidgetAction = action.id;
      handled = true;
      Navigator.of(context).popUntil((r) => r.isFirst);
      setState(
        () =>
            _index = ['discover', 'route'].contains(action.destination) ? 1 : 0,
      );
      if (action.destination.startsWith('widget_')) {
        if (mounted) {
          unawaited(
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => DesktopWidgetsPage(
                  controller: c,
                  initialKind: action.destination.substring(7),
                ),
              ),
            ),
          );
        }
        return;
      }
      if (['start', 'moment'].contains(action.destination) &&
          !allowAccountAction(context, c)) {
        return;
      }
      if (action.destination == 'start') {
        if (c.activeHike == null) {
          await c.startHike();
          if (mounted) showMessage(context, '已开始徒步记录。');
        } else if (mounted) {
          showMessage(context, '已回到当前徒步，不会重复开始。');
        }
      } else if (action.destination == 'moment') {
        _offeredRecovered = true;
        if (mounted) {
          unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => CheckInEditor(
                  controller: c,
                  recoveredPhoto: c.recoveredPhoto,
                ),
              ),
            ),
          );
        }
      } else {
        if (c.computer == null) {
          if (mounted) showMessage(context, '请先在“我的”连接电脑／NAS 并登录，再刷新圈内发现。');
          return;
        }
        if (action.destination == 'route' &&
            action.scope != DesktopWidgetBridge.scope(c.computer)) {
          if (mounted) showMessage(context, '连接或账号已改变，请刷新发现后再打开桌面路线。');
          return;
        }
        await c.loadDiscoveries(force: action.destination == 'discover');
        if (action.destination == 'route') {
          DiscoverEntry? entry = c.discoveries
              .where((e) => e.id == action.discoveryId)
              .firstOrNull;
          var offline = false;
          if (entry == null &&
              c.discoverError != null &&
              c.repository.directoryPath != null) {
            final rows = await OfflineRouteStore(
              Directory('${c.repository.directoryPath}/offline-routes'),
            ).load();
            entry = rows.where((e) => e.id == action.discoveryId).firstOrNull;
            offline = entry != null;
          }
          if (entry == null) {
            if (mounted) showMessage(context, '暂时无法打开这条路线，可能已撤回或当前无法连接 NAS。');
            return;
          }
          final selected = entry;
          if (mounted) {
            unawaited(
              Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => RouteDetail(
                    route: selected.route,
                    controller: c,
                    externalStops: selected.stops,
                    readOnly: true,
                    discoveryId: offline ? null : selected.id,
                    author: selected.author,
                    displayDistance: selected.distanceMeters,
                    originalLoader: offline
                        ? null
                        : (point) async {
                            final id = selected.photoIds[point.id],
                                root = c.repository.directoryPath;
                            if (id == null || root == null) return null;
                            return c.computer?.originalPhoto(
                              id,
                              Directory('$root/discovery-photos'),
                            );
                          },
                  ),
                ),
              ),
            );
          }
        }
      }
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      _consumingWidget = false;
      if (handled && mounted) {
        unawaited(Future<void>.microtask(_consumeWidgetAction));
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_consumeWidgetAction());
      unawaited(widget.controller.syncTracking());
      unawaited(widget.controller.loadRecordStatuses());
      if (widget.controller.signedIn && !widget.controller.accountSyncing) {
        unawaited(widget.controller.synchronizeFavorites());
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      if (!c.ready) {
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(30),
              child: c.failure == null
                  ? const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.landscape_outlined, color: forest, size: 45),
                        SizedBox(height: 18),
                        Text(
                          '迹忆',
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 18),
                        CircularProgressIndicator(),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(c.failure!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: c.initialize,
                          child: const Text('重新打开'),
                        ),
                      ],
                    ),
            ),
          ),
        );
      }
      if (c.signedIn && c.recoveredPhoto != null && !_offeredRecovered) {
        _offeredRecovered = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CheckInEditor(
                  controller: c,
                  recoveredPhoto: c.recoveredPhoto,
                ),
              ),
            );
          }
        });
      }
      if (c.activeHike != null && _shownActive != c.activeHike!.id) {
        _shownActive = c.activeHike!.id;
        _index = 0;
      }
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              AccountSyncBanner(controller: c),
              Expanded(
                child: IndexedStack(
                  index: _index,
                  children: [
                    TickerMode(
                      enabled: _index == 0,
                      child: MapHome(
                        key: ValueKey(c.computer),
                        controller: c,
                        visible: _index == 0,
                      ),
                    ),
                    DiscoverPage(key: ValueKey(c.computer), controller: c),
                    MyRecordsPage(key: ValueKey(c.computer), controller: c),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          height: 70,
          selectedIndex: _index,
          backgroundColor: Colors.white,
          indicatorColor: const Color(0xFFE8F0E3),
          onDestinationSelected: (i) {
            setState(() => _index = i);
            if (i == 2) unawaited(c.loadRecordStatuses());
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.map_outlined),
              selectedIcon: Icon(Icons.map),
              label: '地图',
            ),
            NavigationDestination(
              icon: Icon(Icons.explore_outlined),
              selectedIcon: Icon(Icons.explore),
              label: '发现',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: '我的',
            ),
          ],
        ),
      );
    },
  );
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.dispose();
    super.dispose();
  }
}

class MapHome extends StatefulWidget {
  final AppController controller;
  final bool visible;
  const MapHome({super.key, required this.controller, this.visible = true});
  @override
  State<MapHome> createState() => _MapHomeState();
}

class _MapHomeState extends State<MapHome> with WidgetsBindingObserver {
  Timer? _gpsTimer;
  bool _readingGps = false;
  bool _foreground = true;
  Map<String, dynamic> _gpsStatus = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused;
    _configureGps();
  }

  void _configureGps() {
    _gpsTimer?.cancel();
    final enabled = widget.visible && _foreground && widget.controller.signedIn;
    unawaited(PlatformBridge.setLocationPreview(enabled));
    if (enabled) {
      unawaited(_readGps());
      _gpsTimer = Timer.periodic(const Duration(seconds: 3), (_) => _readGps());
    }
  }

  Future<void> _readGps() async {
    if (_readingGps ||
        !mounted ||
        !widget.visible ||
        !_foreground ||
        !widget.controller.signedIn) {
      return;
    }
    _readingGps = true;
    try {
      await PlatformBridge.setLocationPreview(true);
      final status = await PlatformBridge.locationStatus();
      if (!mounted ||
          !widget.visible ||
          !_foreground ||
          !widget.controller.signedIn) {
        return;
      }
      final sample = status['sample'];
      if (sample is Map && (status['ageSeconds'] as num? ?? 999) <= 30) {
        final location = GeoSample.fromJson(Map<String, dynamic>.from(sample));
        if (location.valid) widget.controller.currentLocation = location;
      }
      setState(() => _gpsStatus = status);
    } catch (_) {
      if (mounted) setState(() => _gpsStatus = {});
    } finally {
      _readingGps = false;
    }
  }

  @override
  void didUpdateWidget(covariant MapHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) _configureGps();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _configureGps();
  }

  @override
  void dispose() {
    _gpsTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(PlatformBridge.setLocationPreview(false));
    super.dispose();
  }

  final _recommendations = RouteRecommendations();
  RouteCandidate? get _recommendation =>
      _recommendations.select(widget.controller).firstOrNull;
  final _map = GlobalKey<MemoryMapState>();
  bool _example = true;
  CheckIn? _selected;
  bool _locating = false;
  bool _starting = false;
  String? _followProgressId;
  double? _lastAlong;
  final _followFeedback = FollowFeedback();
  double _lastWalked = 0;

  HikeRecord? get _route {
    final c = widget.controller;
    if (c.activeHike != null) return c.activeHike;
    if (_example) return _recommendation?.route;
    final routes = c.hikes.where((r) => r.isDemo == _example).toList();
    return routes.isEmpty ? null : routes.first;
  }

  Future<void> _compose() async {
    if (!allowAccountAction(context, widget.controller)) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CheckInEditor(controller: widget.controller),
      ),
    );
    if (mounted) {
      setState(() {
        _example = false;
        _selected = null;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _map.currentState?.fit(),
    );
  }

  Future<void> _locate() async {
    if (!allowAccountAction(context, widget.controller)) return;
    setState(() => _locating = true);
    try {
      final p = await widget.controller.locate();
      if (p != null && mounted) {
        setState(() {
          _example = false;
          _selected = null;
        });
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _map.currentState?.locate(p),
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _start() async {
    if (!allowAccountAction(context, widget.controller)) return;
    if (_starting) return;
    setState(() => _starting = true);
    try {
      final now = DateTime.now();
      final title = await showHikeTitleDialog(
        context,
        initialTitle: '${now.month}月${now.day}日的徒步',
        starting: true,
      );
      if (title == null || !mounted) return;
      await widget.controller.startHike(title: title);
      if (mounted) {
        setState(() {
          _example = false;
          _selected = null;
        });
      }
    } catch (e) {
      if (mounted) showMessage(context, e);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _finish() async {
    try {
      final route = await widget.controller.finishHike();
      if (mounted && route != null) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                RouteDetail(route: route, controller: widget.controller),
          ),
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final route = _route;
    final active = c.activeHike;
    final stops = active == null && _example
        ? _recommendation?.stops ?? <CheckIn>[]
        : (active != null || _example) && route != null
        ? c.stopsFor(route.id)
        : c.checkIns.where((p) => !p.isDemo).toList();
    if (_selected != null) {
      _selected = c.checkIns.where((p) => p.id == _selected!.id).firstOrNull;
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(21, 10, 16, 13),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '迹忆',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4,
                        color: Color(0xFF21362A),
                      ),
                    ),
                    Text(
                      '留下路上的喜欢',
                      style: TextStyle(
                        fontSize: 11,
                        color: Color(0xFF69776D),
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F0E3),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Text(
                  'DEMO 0.16.2',
                  style: TextStyle(
                    fontSize: 10,
                    color: forest,
                    letterSpacing: .6,
                  ),
                ),
              ),
            ],
          ),
        ),
        LocationStatusStrip(status: _gpsStatus),
        Expanded(
          child: Stack(
            children: [
              MemoryMap(
                key: _map,
                points: route?.points ?? [],
                referencePoints: active?.followPlan?.referencePoints ?? [],
                checkIns: stops,
                currentLocation: c.currentLocation,
                isDemo: route?.isDemo ?? false,
                selectedId: _selected?.id,
                onSelect: (p) {
                  setState(() => _selected = p);
                  openStoryViewer(
                    context,
                    stops,
                    initialIndex: stops.indexWhere((s) => s.id == p.id),
                  );
                },
                showControls: false,
                fitPadding: const EdgeInsets.fromLTRB(45, 110, 45, 330),
              ),
              Positioned(
                left: 14,
                top: 14,
                child: Material(
                  color: Colors.white,
                  elevation: 2,
                  borderRadius: BorderRadius.circular(25),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _scope(
                          '我的足迹',
                          !_example || active != null,
                          () => setState(() {
                            _example = false;
                            _selected = null;
                          }),
                        ),
                        _scope(
                          '推荐路线',
                          _example && active == null,
                          () => setState(() {
                            _example = true;
                            _selected = null;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 14,
                top: 15,
                child: Material(
                  color: Colors.white,
                  elevation: 2,
                  borderRadius: BorderRadius.circular(17),
                  child: IconButton(
                    onPressed: () => _map.currentState?.fit(),
                    tooltip: '整条路线',
                    icon: const Icon(Icons.fit_screen, color: forest),
                  ),
                ),
              ),
              Positioned(
                right: 14,
                top: 72,
                child: Material(
                  color: Colors.white,
                  elevation: 2,
                  borderRadius: BorderRadius.circular(17),
                  child: IconButton(
                    onPressed: _locating ? null : _locate,
                    tooltip: '定位到我',
                    icon: _locating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location, color: forest),
                  ),
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 54,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (active == null)
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: _starting ? null : _start,
                              icon: const Icon(Icons.hiking, size: 18),
                              label: Text(_starting ? '正在开始…' : '开始徒步'),
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: forest,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _compose,
                              icon: const Icon(
                                Icons.photo_camera_outlined,
                                size: 19,
                              ),
                              label: const Text('记一刻'),
                            ),
                          ),
                        ],
                      ),
                    if (active == null) const SizedBox(height: 12),
                    if (active != null)
                      _trackingCard(active)
                    else if (_selected != null)
                      _momentCard(_selected!)
                    else
                      _routeCard(route, stops),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _scope(String label, bool selected, VoidCallback action) => InkWell(
    onTap: () {
      action();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _map.currentState?.fit(),
      );
    },
    borderRadius: BorderRadius.circular(22),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFE8F0E3) : Colors.transparent,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: selected ? forest : const Color(0xFF69776D),
          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
    ),
  );

  Widget _routeCard(HikeRecord? route, List<CheckIn> stops) => Card(
    child: Padding(
      padding: const EdgeInsets.all(17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                route?.isDemo ?? false
                    ? Icons.auto_awesome_outlined
                    : Icons.lock_outline,
                size: 13,
                color: forest,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  _example
                      ? (_recommendation?.entry == null
                            ? '推荐示例 · 只读参考'
                            : '推荐路线 · ${_recommendation!.entry!.author}')
                      : '自己的记录 · 仅自己可见',
                  style: const TextStyle(fontSize: 11, color: forest),
                ),
              ),
              if (route != null)
                InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => RouteDetail(
                        route: route,
                        controller: widget.controller,
                        readOnly: _example,
                        externalStops: _example ? stops : null,
                        discoveryId: _example
                            ? _recommendation?.entry?.id
                            : null,
                        author: _example
                            ? _recommendation?.entry?.author
                            : null,
                        displayDistance: _example
                            ? _recommendation?.entry?.distanceMeters
                            : null,
                        originalLoader:
                            !_example || _recommendation?.entry == null
                            ? null
                            : (point) async {
                                final id = _recommendation!
                                        .entry!
                                        .photoIds[point.id],
                                    root = widget
                                        .controller
                                        .repository
                                        .directoryPath;
                                if (id == null || root == null) return null;
                                return widget.controller.computer
                                    ?.originalPhoto(
                                      id,
                                      Directory('$root/discovery-photos'),
                                    );
                              },
                      ),
                    ),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Text(
                      '查看路线 ↗',
                      style: TextStyle(fontSize: 11, color: forest),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            route?.title ?? '从这一刻，留下第一条足迹',
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: Color(0xFF21362A),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            route != null ? '一条路，和路上值得记住的瞬间。' : '拍照写几句话，也可以开始记录一段徒步。',
            style: const TextStyle(fontSize: 12, color: Color(0xFF69776D)),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Wrap(
            spacing: 15,
            runSpacing: 5,
            children: [
              if (route != null)
                _meta(
                  Icons.route_outlined,
                  '${(((_example ? _recommendation?.entry?.distanceMeters : null) ?? route.distanceMeters) / 1000).toStringAsFixed(2)} km',
                ),
              _meta(Icons.photo_library_outlined, '${stops.length} 个瞬间'),
              _meta(Icons.shield_outlined, _example ? '推荐参考' : '本机保存'),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _momentCard(CheckIn point) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_on_outlined, color: forest, size: 14),
              const SizedBox(width: 5),
              const Expanded(
                child: Text(
                  '沿途的一刻',
                  style: TextStyle(fontSize: 11, color: forest),
                ),
              ),
              IconButton(
                onPressed: () => setState(() => _selected = null),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 16),
              ),
            ],
          ),
          Text(
            point.title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          if (point.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                point.note,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: Color(0xFF69776D),
                ),
              ),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 15,
            runSpacing: 6,
            children: [
              _meta(
                Icons.terrain,
                point.location?.altitude != null
                    ? '海拔 ${point.location!.altitude!.toStringAsFixed(0)} m'
                    : '海拔 —',
              ),
              _meta(Icons.schedule, dateLabel(point.createdAt)),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _trackingCard(HikeRecord route) => Card(
    child: Padding(
      padding: const EdgeInsets.all(17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                route.status == 'paused'
                    ? Icons.pause_circle_outline
                    : Icons.radio_button_checked,
                size: 14,
                color: forest,
              ),
              const SizedBox(width: 6),
              Text(
                route.status == 'paused' ? '徒步已暂停' : '正在记录这段路',
                style: const TextStyle(fontSize: 12, color: forest),
              ),
              const Spacer(),
              const Icon(Icons.lock_outline, size: 13, color: forest),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                child: Text(
                  route.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '修改徒步名称',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined, size: 17),
                onPressed: () async {
                  final title = await showHikeTitleDialog(
                    context,
                    initialTitle: route.title,
                  );
                  if (title == null) return;
                  try {
                    await widget.controller.renameHike(route.id, title);
                  } catch (error) {
                    if (mounted) showMessage(context, error);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _stat(
                  (route.distanceMeters / 1000).toStringAsFixed(2),
                  '实走公里',
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: _stat(durationLabel(route.elapsedSeconds), '记录时长'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _stat(
                  route.averageSpeedKmh?.toStringAsFixed(2) ?? '—',
                  '平均速度 / km/h',
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: _stat(
                  route.ascentMeters?.toStringAsFixed(0) ?? '—',
                  '累计爬升 / 米',
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          const Text(
            '暂停时间不计入',
            style: TextStyle(fontSize: 10, color: Color(0xFF69776D)),
          ),
          const SizedBox(height: 14),
          if (route.followPlan != null) _followStatus(route),
          if (route.points.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                route.status == 'paused'
                    ? '暂停中，继续后开始记录轨迹。'
                    : '正在等待可靠定位，请到开阔处稍候。',
                style: const TextStyle(fontSize: 11, color: Color(0xFF69776D)),
              ),
            ),
          if (route.points.isNotEmpty && route.status == 'recording')
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                DateTime.now()
                            .difference(route.points.last.timestamp)
                            .inSeconds >
                        90
                    ? '已超过 90 秒未收到可靠定位，请检查定位信号；记录仍在等待。'
                    : '最近一次可靠定位：${DateTime.now().difference(route.points.last.timestamp).inSeconds.clamp(0, 90)} 秒前',
                style: TextStyle(
                  fontSize: 11,
                  color:
                      DateTime.now()
                              .difference(route.points.last.timestamp)
                              .inSeconds >
                          90
                      ? clay
                      : forest,
                ),
              ),
            ),
          if (widget.controller.trackingWarning != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                widget.controller.trackingWarning!,
                style: const TextStyle(fontSize: 11, color: clay),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    try {
                      await widget.controller.pauseOrResume();
                    } catch (e) {
                      if (mounted) showMessage(context, e);
                    }
                  },
                  child: Text(route.status == 'paused' ? '继续' : '暂停'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: _compose,
                  child: const Text('记一刻'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HoldToFinishButton(
                  key: ValueKey('finish-${route.id}'),
                  onComplete: _finish,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _followStatus(HikeRecord route) {
    final plan = route.followPlan!;
    final position = widget.controller.currentLocation;
    if (_followProgressId != route.id) {
      _followProgressId = route.id;
      _lastAlong = null;
      _followFeedback.reset();
      _lastWalked = route.distanceMeters;
    }
    final walked = route.distanceMeters;
    final delta = (walked - _lastWalked).clamp(0.0, 100.0);
    final progress = position == null
        ? null
        : RouteFollowService.progress(
            plan,
            position,
            previousAlongMeters: _lastAlong == null
                ? null
                : _lastAlong! + delta,
          );
    if (progress != null && progress.distanceToRoute.isFinite) {
      _lastAlong = progress.alongMeters;
      _lastWalked = walked;
      if (position != null && route.status == 'recording') {
        final notice = _followFeedback.observe(
          plan: plan,
          location: position,
          progress: progress,
          walkedMeters: walked,
        );
        final nearby = _followFeedback.nearbyCheckpoint(plan, position);
        if (nearby != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || widget.controller.activeHike?.id != route.id) {
              return;
            }
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('附近的沿途看点：$nearby')));
          });
        }
        if (notice != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || widget.controller.activeHike?.id != route.id) {
              return;
            }
            HapticFeedback.vibrate();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(switch (notice) {
                  FollowNotice.offRoute => '已持续偏离参考路线，请停下查看地图和实际路况。',
                  FollowNotice.backOnRoute => '已回到参考路线附近。',
                  FollowNotice.arrived => '已接近参考路线终点。记录继续保留，请确认后长按结束。',
                }),
              ),
            );
          });
        }
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '跟走 · ${plan.title}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: forest,
            ),
          ),
          Text(
            progress == null || !progress.distanceToRoute.isFinite
                ? '蓝色为参考路线，橙色为实际走过；等待当前位置。'
                : '距参考线 ${progress.distanceToRoute.round()} m · 参考进度 ${(progress.alongMeters / 1000).toStringAsFixed(2)} / ${(progress.totalMeters / 1000).toStringAsFixed(2)} km',
            style: const TextStyle(fontSize: 11, color: Color(0xFF69776D)),
          ),
          const Text(
            '累计里程只计算实际轨迹；参考进度不计入里程。',
            style: TextStyle(fontSize: 10, color: Color(0xFF69776D)),
          ),
        ],
      ),
    );
  }

  Widget _meta(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 13, color: const Color(0xFF69776D)),
      const SizedBox(width: 4),
      Text(
        text,
        style: const TextStyle(fontSize: 11, color: Color(0xFF69776D)),
      ),
    ],
  );
  Widget _stat(String value, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          value,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
        ),
      ),
      Text(
        label,
        style: const TextStyle(fontSize: 10, color: Color(0xFF69776D)),
      ),
    ],
  );
}

class MyRecordsPage extends StatelessWidget {
  final AppController controller;
  const MyRecordsPage({super.key, required this.controller});
  @override
  Widget build(BuildContext context) {
    if (!controller.signedIn) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 30),
          const Icon(Icons.landscape_outlined, size: 56, color: forest),
          const SizedBox(height: 20),
          const Text(
            '登录，留下自己的足迹',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          const Text(
            '未登录时可以浏览推荐示例。登录电脑／NAS 账号后，开始徒步、记一刻、收藏路线，并恢复自己的备份。',
            style: TextStyle(height: 1.8),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: controller.loggingOut
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ComputerSettings(controller: controller),
                    ),
                  ),
            child: Text(controller.loggingOut ? '正在清理本机数据…' : '登录／加入圈子'),
          ),
          TextButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => DesktopWidgetsPage(controller: controller),
              ),
            ),
            icon: const Icon(Icons.widgets_outlined),
            label: const Text('添加桌面小组件'),
          ),
        ],
      );
    }
    final routes = controller.hikes.where((r) => !r.isDemo).toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    final stops = controller.checkIns.where((p) => !p.isDemo).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final distance = routes.fold<double>(0, (sum, r) => sum + r.distanceMeters);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
      children: [
        Row(
          children: [
            const CircleAvatar(
              radius: 24,
              backgroundColor: Color(0xFFE8F0E3),
              child: Icon(Icons.landscape_outlined, color: forest, size: 27),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                '我的足迹',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              onPressed: () => _settings(context),
              tooltip: '设置',
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFFE8F0E3),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${routes.length} 次徒步，${stops.length} 个瞬间',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '走过 ${(distance / 1000).toStringAsFixed(2)} km · 私人记录保存在本机',
                style: const TextStyle(fontSize: 12, color: Color(0xFF69776D)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.widgets_outlined, color: forest),
          title: const Text('桌面小组件'),
          subtitle: const Text('开始徒步、记一刻与发现轮播'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DesktopWidgetsPage(controller: controller),
            ),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.home_outlined, color: forest),
          title: const Text('连接我的电脑'),
          subtitle: Text(
            controller.computer == null
                ? '私人备份、圈内分享与 H5 链接'
                : '已连接 ${controller.computer!.name}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ComputerSettings(controller: controller),
            ),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.map_outlined, color: forest),
          title: const Text('地图配置'),
          subtitle: const Text('填写自己的 Android 地图 Key'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const MapSettings())),
        ),
        if (controller.computer != null) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.backup_outlined, color: forest),
            title: const Text('备份与恢复'),
            subtitle: Text(
              controller.pendingBackupCount > 0
                  ? '${controller.pendingBackupCount} 项等待完成'
                  : '查看备份状态，恢复到本机',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => BackupManager(controller: controller),
              ),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.ios_share, color: forest),
            title: const Text('发布与分享管理'),
            subtitle: const Text('完整备份、发现副本和有效链接'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PublicationManager(controller: controller),
              ),
            ),
          ),
        ],
        _section(context, '徒步记录 · ${routes.length} 条', routes.length, false),
        const SizedBox(height: 10),
        if (routes.isEmpty) const _EmptyRecord('还没有自己的徒步，去地图点“开始徒步”吧。'),
        if (routes.isNotEmpty)
          RouteGallery(
            preferences: controller.galleryPreferences,
            preferenceKey: 'mine.routes',
            items: routes.take(4).map((r) => _routeItem(context, r)).toList(),
          ),
        const SizedBox(height: 20),
        _section(
          context,
          '打卡瞬间 · ${stops.length} 条 · ${stops.fold<int>(0, (count, stop) => count + stop.allPhotoPaths.length)} 张照片',
          stops.length,
          true,
        ),
        const SizedBox(height: 8),
        if (stops.isEmpty) const _EmptyRecord('拍照、写文字，留下路上喜欢的事。'),
        if (stops.isNotEmpty)
          StoryGallery(
            preferences: controller.galleryPreferences,
            preferenceKey: 'mine.moments',
            stops: stops.take(4).toList(),
            onOpen: (p) => _showMoment(context, p),
          ),
        const SizedBox(height: 24),
        FavoritesSection(controller: controller),
      ],
    );
  }

  Widget _section(
    BuildContext context,
    String title,
    int count,
    bool moments,
  ) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      if (count > 0)
        TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RecordsLibrary(
                controller: controller,
                moments: moments,
                routeItem: _routeItem,
                onMoment: _showMoment,
              ),
            ),
          ),
          child: Text(count > 4 ? '查看全部' : '查看全部／管理'),
        ),
    ],
  );

  RouteGalleryItem _routeItem(BuildContext context, HikeRecord route) =>
      RouteGalleryItem(
        route: route,
        stops: controller.stopsFor(route.id),
        compactStatus: controller.recordStatuses[route.id]?.published == true
            ? '发现 · 已发布'
            : controller.recordStatuses[route.id]?.visibility == 'circle'
            ? '圈内备份 · 未发布'
            : '仅自己 · 未发布',
        onOpen: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => RouteDetail(route: route, controller: controller),
          ),
        ),
        status: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RecordVisibilityBadge(
              controller: controller,
              routeId: route.id,
              compact: true,
            ),
            Text(
              controller.backupLabel(route),
              style: const TextStyle(fontSize: 10, color: Color(0xFF69776D)),
            ),
          ],
        ),
        menu: PopupMenuButton<String>(
          tooltip: '路线操作',
          onSelected: (_) => _deleteRoute(context, route),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'delete', child: Text('删除路线和关联打卡')),
          ],
        ),
      );

  Future<void> _showMoment(BuildContext context, CheckIn p) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(21, 0, 21, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (p.photoPath != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: SizedBox(
                      height: 220,
                      width: double.infinity,
                      child: GestureDetector(
                        onTap: () =>
                            openStoryViewer(context, [p], initialIndex: 0),
                        child: memoryPhoto(p.photoPath),
                      ),
                    ),
                  ),
                const SizedBox(height: 15),
                Text(
                  p.title,
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(p.note, style: const TextStyle(height: 1.7)),
                const SizedBox(height: 13),
                Text(
                  dateLabel(p.createdAt),
                  style: const TextStyle(fontSize: 12, color: forest),
                ),
                if (p.location != null)
                  Text(
                    '${p.location!.latitude.toStringAsFixed(6)}, ${p.location!.longitude.toStringAsFixed(6)}\n海拔 ${p.location!.altitude?.toStringAsFixed(1) ?? '—'} m · 精度 ±${p.location!.accuracy?.toStringAsFixed(0) ?? '—'} m',
                    style: const TextStyle(fontSize: 12, height: 1.7),
                  ),
                const SizedBox(height: 17),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          Navigator.pop(sheet);
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => CheckInEditor(
                                controller: controller,
                                existing: p,
                              ),
                            ),
                          );
                        },
                        child: const Text('编辑'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextButton(
                        onPressed: () async {
                          final confirmed = await showDialog<bool>(
                            context: sheet,
                            builder: (dialog) => AlertDialog(
                              title: const Text('删除这条打卡？'),
                              content: const Text(
                                '将从这台手机的记录中移除。电脑备份和已经分享的内容不会自动删除。',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(dialog, false),
                                  child: const Text('保留'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(dialog, true),
                                  child: const Text('确认删除'),
                                ),
                              ],
                            ),
                          );
                          if (confirmed != true) return;
                          try {
                            await controller.removeCheckIn(p.id);
                            if (sheet.mounted) Navigator.pop(sheet);
                          } catch (error) {
                            if (sheet.mounted) showMessage(sheet, error);
                          }
                        },
                        child: const Text('删除记录'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _deleteRoute(BuildContext context, HikeRecord route) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条路线？'),
        content: const Text('将删除手机上的轨迹、关联打卡及不再被其他记录使用的照片。电脑备份和已发布内容不会自动删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除路线'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await controller.removeRoute(route.id);
      } catch (e) {
        if (context.mounted) showMessage(context, e);
      }
    }
  }

  Future<void> _settings(BuildContext context) async {
    final input = TextEditingController(text: controller.shareBaseUrl);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Demo 设置'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '分享服务地址',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: input,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(hintText: 'https://你的分享服务地址'),
              ),
              const SizedBox(height: 12),
              const Text(
                '留空时，仍可预览与分享网页文件、导出路线图片。在线链接需要运行分享服务；本机或局域网地址仅在相应网络可访问。',
                style: TextStyle(fontSize: 12, height: 1.7),
              ),
              const SizedBox(height: 16),
              const Text(
                '迹忆 Demo 0.16.2\n本机记录默认私密。支持桌面小组件、电脑／NAS 备份恢复、圈内发现、评论回复和路线手记。',
                style: TextStyle(fontSize: 12, height: 1.7),
              ),
              TextButton(
                onPressed: () async {
                  final text = await rootBundle.loadString(
                    'assets/ATTRIBUTION.md',
                  );
                  if (ctx.mounted) {
                    showDialog<void>(
                      context: ctx,
                      builder: (c) => AlertDialog(
                        title: const Text('地图与素材来源'),
                        content: SingleChildScrollView(
                          child: Text(
                            text,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    );
                  }
                },
                child: const Text('地图与素材来源'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await controller.updateShareServer(input.text);
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                if (ctx.mounted) showMessage(ctx, e);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    input.dispose();
  }
}

class _EmptyRecord extends StatelessWidget {
  final String text;
  const _EmptyRecord(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        color: Color(0xFF69776D),
        height: 1.7,
      ),
    ),
  );
}
