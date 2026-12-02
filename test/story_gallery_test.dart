import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/widgets/story_gallery.dart';

void main() {
  testWidgets(
    'one check-in groups multiple photos and viewer swipes without changing the selected point',
    (tester) async {
      final point = CheckIn(
        id: 'multi',
        title: '同一个观景点',
        note: '一次打卡两张照片',
        photoPath: 'assets/photos/demo-image-01.jpg',
        photoPaths: const [
          'assets/photos/demo-image-01.jpg',
          'assets/photos/demo-image-02.jpg',
        ],
        createdAt: DateTime.utc(2026, 11, 5),
      );
      final selected = <CheckIn>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StoryGallery(stops: [point], onSelect: selected.add),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 张'), findsOneWidget);
      expect(find.byKey(const ValueKey('story-card-multi')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('story-card-multi')));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('story-photo-pages')),
        const Offset(-700, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(selected.every((s) => identical(s, point)), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  final stops = List.generate(
    3,
    (index) => CheckIn(
      id: 'story-$index',
      title: '沿途照片 ${index + 1}',
      note: '停在这里记下一段完整的故事。' * 12,
      photoPath: [
        'assets/photos/bg-masthead.jpg',
        'assets/photos/demo-image-01.jpg',
        'assets/photos/demo-image-02.jpg',
      ][index],
      createdAt: DateTime.utc(2026, 11, 5, 3, index),
      location: GeoSample(
        latitude: 30.2,
        longitude: 120.1 + index * .001,
        altitude: 497,
        accuracy: 8,
        timestamp: DateTime.utc(2026, 11, 5),
      ),
    ),
  );

  testWidgets(
    'three layouts fit 320px, and cards can swipe then open the record',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final selected = <CheckIn>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [StoryGallery(stops: stops, onSelect: selected.add)],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('story-layout-single')), findsOneWidget);
      await tester.tap(find.text('双列'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('story-layout-grid')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('卡片'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('story-layout-cards')), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('story-card-pages')),
        const Offset(-250, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 / 3 · 左右滑动，点开看完整图片'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('story-card-story-1')));
      await tester.pumpAndSettle();
      expect(selected.single, same(stops[1]));
      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.text('沿途照片 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'full photo uses contain, supports zoom, paging and all metadata',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final selected = <CheckIn>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: TextButton(
                  onPressed: () => openStoryViewer(
                    context,
                    stops,
                    initialIndex: 0,
                    onSelect: selected.add,
                  ),
                  child: const Text('打开完整图片'),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('打开完整图片'));
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image).first);
      expect(image.fit, BoxFit.contain);
      expect(image.image, isNot(isA<ResizeImage>()));
      final viewer = find.byType(InteractiveViewer).first;
      await tester.tap(viewer);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(viewer);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        greaterThan(1),
      );
      expect(find.text('双击还原'), findsOneWidget);
      await tester.tap(viewer);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(viewer);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('story-photo-pages')),
        const Offset(-340, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(selected.last, same(stops[1]));
      final note = tester.widget<Text>(find.text(stops[1].note));
      expect(note.maxLines, isNull);
      await tester.drag(
        find.byKey(const ValueKey('story-information-story-1')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('海拔 497 m'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭图片'));
      await tester.pumpAndSettle();
      expect(find.text('打开完整图片'), findsOneWidget);
    },
  );

  testWidgets('a shared story never presents the sentinel timestamp as real', (
    tester,
  ) async {
    final shared = CheckIn(
      id: 'shared',
      title: '作者分享的瞬间',
      note: '只分享故事，不分享时间',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openStoryViewer(context, [shared]),
              child: const Text('查看'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.text('作者未分享具体时间'), findsOneWidget);
    expect(find.textContaining('1970年'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('full resolution is loaded only for the selected image', (
    tester,
  ) async {
    final requested = <CheckIn>[];
    final pending = Completer<String?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openStoryViewer(
                context,
                stops,
                originalLoader: (stop) {
                  requested.add(stop);
                  return stop.id == stops.first.id
                      ? pending.future
                      : Future.value(stop.photoPath);
                },
              ),
              child: const Text('查看原图'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看原图'));
    await tester.pumpAndSettle();
    expect(requested, [same(stops.first)]);
    expect(find.text('正在读取完整图片…'), findsOneWidget);
    pending.complete(stops.first.photoPath);
    await tester.pumpAndSettle();
    expect(find.text('正在读取完整图片…'), findsNothing);
    await tester.drag(
      find.byKey(const ValueKey('story-photo-pages')),
      const Offset(-700, 0),
    );
    await tester.pumpAndSettle();
    expect(requested.length, 2);
    expect(requested.last, same(stops[1]));
    expect(tester.takeException(), isNull);
  });
}
