import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/main.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/screens/computer_settings.dart';
import 'package:jiyi_demo/screens/discover_page.dart';
import 'package:jiyi_demo/screens/favorites_library.dart';
import 'package:jiyi_demo/screens/records_library.dart';
import 'package:jiyi_demo/services/discover_entry.dart';
import 'package:jiyi_demo/services/desktop_widget_bridge.dart';
import 'package:jiyi_demo/services/route_recommendations.dart';
import 'package:jiyi_demo/widgets/route_gallery.dart';
import 'support/signed_in.dart';

HikeRecord route(String id) => HikeRecord(
  id: id,
  title: '山间路线 $id',
  startedAt: DateTime(2026, 11, 6),
  elapsedSeconds: 3600,
  description: '山路和溪流，路上的风景留给下一次出发。',
);
DiscoverEntry entry(String id) => DiscoverEntry(
  id: id,
  author: '朋友 $id',
  own: false,
  route: route('discovery-$id'),
  stops: [
    CheckIn(
      id: 'photo-$id',
      title: '沿途的山风',
      note: '一段安静的小路',
      createdAt: DateTime(2026),
      photoPath: 'assets/photos/demo-image-01.jpg',
    ),
  ],
  distanceMeters: 5320,
  photoIds: {},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.jiyi/platform');
  Future<void> drain(WidgetTester tester, AppController c) async {
    var done = false;
    Future.wait([
      c.repository.flush(),
      c.galleryPreferences.flush(),
    ]).then((_) => done = true);
    for (var i = 0; i < 200 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(done, true);
  }

  setUp(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null),
  );
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    DesktopWidgetBridge.platformOverride = null;
  });
  Future<({Directory dir, AppController c})> fixture({
    WidgetTester? tester,
  }) async {
    final dir = await Directory.systemTemp.createTemp('jiyi-session-');
    final c = AppController(JiyiRepository(directory: dir));
    await c.initialize();
    addTearDown(() async {
      if (tester != null) {
        await tester.pumpWidget(const SizedBox());
        await drain(tester, c);
        c.dispose();
        await tester.runAsync(() => dir.delete(recursive: true));
        return;
      }
      c.dispose();
      await c.repository.flush();
      await c.galleryPreferences.flush();
      await dir.delete(recursive: true);
    });
    return (dir: dir, c: c);
  }

  test(
    'anonymous creation is rejected before GPS, photo import or favorite writes',
    () async {
      final f = await fixture();
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            calls++;
            return true;
          });
      await expectLater(f.c.startHike(), throwsStateError);
      await expectLater(
        f.c.addCheckIn(
          title: '私密瞬间',
          note: '不应保存',
          photoPath: '/does-not-exist.jpg',
        ),
        throwsStateError,
      );
      await expectLater(
        f.c.toggleFavorite('demo-hike-hangzhou'),
        throwsStateError,
      );
      expect(calls, 0);
      expect(f.c.hikes.every((r) => r.isDemo), true);
      expect(f.c.repository.favorites, isEmpty);
    },
  );

  test(
    'late GPS reply cannot recreate the previous account after logout',
    () async {
      final f = await fixture(), c = f.c;
      c.computer = TestComputer();
      final snapshot = Completer<Map<String, dynamic>>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'snapshot') return snapshot.future;
            return null;
          });
      final pending = c.syncTracking();
      await c.logout();
      snapshot.complete({
        'id': 'late-private-walk',
        'status': 'recording',
        'points': [],
      });
      await pending;
      expect(c.routeById('late-private-walk'), isNull);
      expect(c.hikes.every((r) => r.isDemo), true);
    },
  );

  test(
    'logout while a GPS permission prompt is pending cancels the start before recording',
    () async {
      final f = await fixture(), c = f.c;
      c.computer = TestComputer();
      final permission = Completer<bool>(), entered = Completer<void>();
      var starts = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'ensureLocationPermission') {
              entered.complete();
              return permission.future;
            }
            if (call.method == 'startRecording') starts++;
            return null;
          });
      final pending = expectLater(c.startHike(), throwsStateError);
      await entered.future;
      final logout = c.logout();
      permission.complete(true);
      await pending;
      await logout;
      expect(starts, 0);
      expect(c.activeHike, isNull);
    },
  );

  test(
    'logout clears private files, history copies, favorites and layouts and does not resurrect GPS',
    () async {
      final f = await fixture(), c = f.c;
      c.computer = TestComputer();
      final external = File('${f.dir.path}/camera-original.jpg');
      await external.writeAsBytes([1, 2, 3]);
      final ownPhoto = await c.repository.importPhoto(external.path);
      await c.repository.saveHike(route('own'));
      await c.repository.saveCheckIn(
        CheckIn(
          id: 'own-stop',
          title: '私密',
          note: '私密文字',
          routeId: 'own',
          createdAt: DateTime(2026),
          photoPath: ownPhoto,
        ),
      );
      await c.toggleFavorite('own');
      await c.galleryPreferences.setLayout('mine.routes', 'cards');
      final root = c.repository.directoryPath!;
      for (final name in [
        'offline-routes',
        'backup-preview',
        'discovery-photos',
      ]) {
        await Directory('$root/$name').create();
        await File('$root/$name/private.txt').writeAsString('secret');
      }
      var cleared = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'clearLocalAccount') cleared = true;
            if (call.method == 'snapshot' && !cleared) {
              return {'id': 'old-gps', 'status': 'recording', 'points': []};
            }
            return null;
          });
      await c.logout();
      await c.syncTracking();
      expect(cleared, true);
      expect(c.computer, isNull);
      expect(c.logoutPending, false);
      expect(c.hikes.every((r) => r.isDemo), true);
      expect(c.checkIns.every((s) => s.isDemo), true);
      expect(c.repository.favorites, isEmpty);
      expect(await File(ownPhoto).exists(), false);
      expect(await external.exists(), true);
      expect(c.galleryPreferences.layout('mine.routes', 'single'), 'single');
      expect(await File('$root/settings.json').exists(), false);
      expect(await File('$root/records.backup.json').exists(), false);
      expect(
        (await File('$root/records.json').readAsString()).contains('私密'),
        false,
      );
      final reopened = JiyiRepository(directory: f.dir);
      await reopened.initialize();
      expect(reopened.hikes.every((r) => r.isDemo), true);
      expect(
        (await Directory(root).list().toList()).map(
          (e) => e.uri.pathSegments.where((v) => v.isNotEmpty).last,
        ),
        unorderedEquals(['photos', 'records.json']),
      );
    },
  );

  test(
    'interrupted logout marker resumes clearing instead of loading the previous account',
    () async {
      final dir = await Directory.systemTemp.createTemp('jiyi-logout-marker-');
      final repo = JiyiRepository(directory: dir);
      await repo.initialize();
      await repo.saveHike(route('leftover'));
      await File(
        '${repo.directoryPath}/settings.json',
      ).writeAsString(jsonEncode({'logoutPending': true, 'computer': null}));
      final c = AppController(JiyiRepository(directory: dir));
      try {
        await c.initialize();
        expect(c.ready, true);
        expect(c.hikes.every((r) => r.isDemo), true);
        expect(c.signedIn, false);
      } finally {
        c.dispose();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'batch deletion preserves shared files until their last surviving reference is removed',
    () async {
      final f = await fixture(), c = f.c;
      c.computer = TestComputer();
      final photo = File('${c.repository.directoryPath}/photos/shared.jpg');
      await photo.writeAsBytes([1]);
      for (final id in ['a', 'b']) {
        await c.repository.saveHike(route(id));
        await c.repository.saveCheckIn(
          CheckIn(
            id: 's-$id',
            title: id,
            note: '',
            routeId: id,
            createdAt: DateTime(2026),
            photoPath: photo.path,
          ),
        );
      }
      await c.deleteBatch(routes: {'a'});
      expect(c.routeById('a'), isNull);
      expect(c.stopsFor('a'), isEmpty);
      expect(await photo.exists(), true);
      await c.deleteBatch(moments: {'s-b'});
      expect(await photo.exists(), false);
      expect(c.routeById('b'), isNotNull);
      await c.repository.saveHike(
        route('active').copyWith(status: 'recording'),
      );
      await expectLater(
        c.deleteBatch(routes: {'b', 'active'}),
        throwsStateError,
      );
      expect(c.routeById('b'), isNotNull);
      expect(c.routeById('active'), isNotNull);
    },
  );

  test(
    'recommendation uses favorites first, otherwise one stable random discovery',
    () async {
      final f = await fixture(), c = f.c;
      c.computer = TestComputer();
      c.discoveries = [entry('a'), entry('b')];
      final recommendations = RouteRecommendations(random: Random(5));
      final chosen = recommendations.select(c).single.route.id;
      expect(recommendations.select(c).single.route.id, chosen);
      await c.toggleFavorite('discovery-b');
      expect(recommendations.select(c).single.route.id, 'discovery-b');
      await c.toggleFavorite('demo-hike-hangzhou');
      expect(recommendations.select(c), hasLength(2));
      expect(
        favoriteRoutes(c).map((v) => v.route.id),
        unorderedEquals(['discovery-b', 'demo-hike-hangzhou']),
      );
    },
  );

  testWidgets(
    'anonymous map entry opens login rather than a hike or moment editor',
    (tester) async {
      late AppController c;
      await tester.runAsync(() async {
        c = (await fixture(tester: tester)).c;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MapHome(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('记一刻'));
      await tester.pumpAndSettle();
      expect(find.byType(ComputerSettings), findsOneWidget);
      expect(c.checkIns.every((s) => s.isDemo), true);
      Navigator.of(tester.element(find.byType(ComputerSettings))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始徒步'));
      await tester.pumpAndSettle();
      expect(find.byType(ComputerSettings), findsOneWidget);
      expect(c.activeHike, isNull);
      await drain(tester, c);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'favorite preview caps at four, library searches all and grid keeps photos large at 320px',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late AppController c;
      await tester.runAsync(() async {
        c = (await fixture(tester: tester)).c;
        c.computer = TestComputer();
        c.discoveries = [for (var i = 0; i < 5; i++) entry('$i')];
        for (final e in c.discoveries) {
          await c.toggleFavorite(e.route.id);
        }
        final icons = File(
          'D:/soft/flutter_windows_3.41.9-stable/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
        );
        if (await icons.exists()) {
          await (FontLoader('MaterialIcons')..addFont(
                Future.value(ByteData.sublistView(await icons.readAsBytes())),
              ))
              .load();
        }
        final font = File('C:/Windows/Fonts/msyh.ttc');
        if (await font.exists()) {
          await (FontLoader('Roboto')..addFont(
                Future.value(ByteData.sublistView(await font.readAsBytes())),
              ))
              .load();
        }
      });
      final imageKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: JiyiApp.theme,
          home: RepaintBoundary(
            key: imageKey,
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: FavoritesSection(controller: c),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<RouteGallery>(find.byType(RouteGallery)).items,
        hasLength(4),
      );
      await tester.tap(find.text('查看全部'));
      await tester.pumpAndSettle();
      expect(find.text('全部想去的路线'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '朋友 4');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RouteGallery>(find.byType(RouteGallery).last)
            .items
            .single
            .route
            .id,
        'discovery-4',
      );
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('双列').last);
      await tester.pumpAndSettle();
      final ratios = tester.widgetList<AspectRatio>(find.byType(AspectRatio));
      expect(ratios.any((r) => r.aspectRatio == .9), true);
      expect(tester.takeException(), isNull);
      // Render the actual app widgets for visual review, with the real cover images.
      final boundary = tester
          .element(find.byType(Scaffold).last)
          .findAncestorRenderObjectOfType<RenderRepaintBoundary>();
      if (boundary != null) {
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          expect(data, isNotNull);
          expect(data!.lengthInBytes, greaterThan(0));
          if (Platform.environment['JIYI_UPDATE_PREVIEWS'] == '1') {
            final output = File('设计预览/收藏与双列-0.12.png');
            await output.parent.create(recursive: true);
            await output.writeAsBytes(data.buffer.asUint8List());
          }
          image.dispose();
        });
      }
      await drain(tester, c);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'discovery and recommendation gallery layouts have independent persisted keys',
    (tester) async {
      late AppController c;
      await tester.runAsync(() async {
        c = (await fixture(tester: tester)).c;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiscoverPage(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      final keys = tester
          .widgetList<RouteGallery>(find.byType(RouteGallery))
          .map((g) => g.preferenceKey)
          .toList();
      expect(keys, ['discover.routes', 'discover.recommended']);
      await tester.runAsync(
        () => c.galleryPreferences.setLayout('discover.routes', 'cards'),
      );
      await tester.pumpAndSettle();
      expect(
        c.galleryPreferences.layout('discover.recommended', 'single'),
        'single',
      );
      await drain(tester, c);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'batch management can select filtered results, cancel and confirm deletion',
    (tester) async {
      late AppController c;
      await tester.runAsync(() async {
        c = (await fixture(tester: tester)).c;
        c.computer = TestComputer();
        for (final id in ['a', 'b']) {
          await c.repository.saveHike(route(id));
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: RecordsLibrary(
            controller: c,
            routeItem: (_, r) =>
                RouteGalleryItem(route: r, stops: [], onOpen: () {}),
            onMoment: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '路线 a');
      await tester.pumpAndSettle();
      await tester.tap(find.text('批量管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选当前搜索结果'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除（1）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(c.routeById('a'), isNotNull);
      await tester.tap(find.text('删除（1）'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('确认删除'));
      });
      for (var i = 0; i < 200 && c.routeById('a') != null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(c.routeById('a'), isNull);
      expect(c.routeById('b'), isNotNull);
      expect(tester.takeException(), isNull);
      await drain(tester, c);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
