import 'support/signed_in.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/main.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/widgets/route_gallery.dart';
import 'package:jiyi_demo/widgets/record_visibility.dart';
import 'package:jiyi_demo/services/record_status.dart';
import 'package:jiyi_demo/services/backup_entry.dart';

void main() {
  testWidgets(
    'home previews four records and library searches the fifth with responsive layouts',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory dir;
      late AppController c;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('record-browsing-');
        final repo = JiyiRepository(directory: dir);
        await repo.initialize();
        for (var i = 0; i < 5; i++) {
          await repo.saveHike(
            HikeRecord(
              id: 'walk-$i',
              title: '周末徒步 $i',
              startedAt: DateTime(2026, 11, i + 1),
              description: i == 0 ? '独有溪流关键词' : '安静的小路',
              elapsedSeconds: 3600,
            ),
          );
          await repo.saveCheckIn(
            CheckIn(
              id: 'moment-$i',
              title: '路上的风 $i',
              note: '一段文字',
              routeId: 'walk-$i',
              createdAt: DateTime(2026, 11, i + 1),
            ),
          );
        }
        c = AppController(repo)..computer = TestComputer();
        final font = File('C:/Windows/Fonts/msyh.ttc');
        if (await font.exists()) {
          final loader = FontLoader('Roboto')
            ..addFont(
              Future.value(ByteData.sublistView(await font.readAsBytes())),
            );
          await loader.load();
        }
      });
      addTearDown(() async {
        c.dispose();
        await dir.delete(recursive: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MyRecordsPage(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      final galleries = tester.widgetList<RouteGallery>(
        find.byType(RouteGallery),
      );
      expect(galleries.single.items, hasLength(4));
      expect(galleries.single.items.any((r) => r.route.id == 'walk-0'), false);
      await tester.ensureVisible(find.text('查看全部').first);
      await tester.tap(find.text('查看全部').first);
      await tester.pumpAndSettle();
      expect(find.text('全部徒步记录'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '独有溪流关键词');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RouteGallery>(find.byType(RouteGallery).last)
            .items
            .single
            .route
            .id,
        'walk-0',
      );
      await tester.tap(find.text('双列').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('卡片').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'published marker reflects a local edit without changing published revision',
    (tester) async {
      late Directory dir;
      late AppController c;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('publication-marker-');
        final repo = JiyiRepository(directory: dir);
        await repo.initialize();
        final r = HikeRecord(id: 'own', title: '原名', startedAt: DateTime(2026));
        await repo.saveHike(r);
        c = AppController(repo)..computer = TestComputer();
        c.recordStatuses['own'] = RecordStatus(
          localId: 'own',
          recordId: 'backup',
          visibility: 'private',
          published: true,
          revision: 2,
          sourceMarker: backupFingerprint(r, []),
        );
      });
      addTearDown(() async {
        c.dispose();
        await dir.delete(recursive: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecordVisibilityBadge(controller: c, routeId: 'own'),
          ),
        ),
      );
      expect(find.text('发现 · 已发布 · 第 2 版'), findsOneWidget);
      await tester.runAsync(
        () => c.repository.updateHike('own', (r) => r.copyWith(title: '新名')),
      );
      c.refresh();
      await tester.pump();
      expect(find.text('发现 · 有更新未发布'), findsOneWidget);
      expect(c.recordStatuses['own']!.revision, 2);
    },
  );

  testWidgets('photo route gallery renders at phone width for visual review', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xFFF8FAF6),
          cardTheme: CardThemeData(
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(23),
            ),
          ),
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF406647)),
        ),
        home: RepaintBoundary(
          key: key,
          child: Scaffold(
            appBar: AppBar(title: const Text('全部徒步记录')),
            body: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                RouteGallery(
                  items: [
                    for (var i = 0; i < 2; i++)
                      RouteGalleryItem(
                        route: HikeRecord(
                          id: 'preview-$i',
                          title: i == 0 ? '把周末留给山野' : '溪流旁的慢行',
                          startedAt: DateTime(2026, 11, 6),
                          elapsedSeconds: 4500,
                          description: '沿着树影和溪水，慢慢走过这一程。',
                          difficulty: '轻松',
                        ),
                        stops: [
                          CheckIn(
                            id: 's-$i',
                            title: '山风',
                            note: '风吹过树叶。',
                            createdAt: DateTime(2026),
                            photoPath: i == 0
                                ? 'assets/photos/demo-image-01.jpg'
                                : 'assets/photos/demo-image-02.jpg',
                          ),
                        ],
                        onOpen: () {},
                        author: '沿途的朋友',
                        distance: 5800,
                        ascent: 260,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final context = tester.element(find.byType(RouteGallery));
      await precacheImage(
        const AssetImage('assets/photos/demo-image-01.jpg'),
        context,
      );
      await precacheImage(
        const AssetImage('assets/photos/demo-image-02.jpg'),
        context,
      );
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('双列'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final picture = await boundary.toImage(pixelRatio: 2);
      final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      expect(bytes, isNotNull);
      expect(bytes!.lengthInBytes, greaterThan(0));
      if (Platform.environment['JIYI_UPDATE_PREVIEWS'] == '1') {
        final output = File('.qa/route-gallery-0.9.png');
        await output.parent.create(recursive: true);
        await output.writeAsBytes(bytes.buffer.asUint8List());
      }
      picture.dispose();
    });
  });
}
