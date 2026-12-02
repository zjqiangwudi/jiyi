import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/widgets/route_gallery.dart';
import 'package:jiyi_demo/widgets/story_gallery.dart';

void main() {
  testWidgets(
    'route carousel hugs short and long cards and restores the selected page height',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final items = [
        for (var i = 0; i < 2; i++)
          RouteGalleryItem(
            route: HikeRecord(
              id: 'route-$i',
              title: i == 0 ? '短路线' : '内容更多的路线',
              startedAt: DateTime(2026),
              elapsedSeconds: 300,
            ),
            stops: const [],
            onOpen: () {},
            status: SizedBox(
              height: i == 0 ? 20 : 160,
              child: Text(i == 0 ? '仅自己' : '状态与更新说明'),
            ),
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                RouteGallery(items: items),
                const Text('下面的模块'),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('卡片'));
      await tester.pumpAndSettle();
      final shortCard = find.widgetWithText(Card, '短路线');
      final height = tester.getSize(shortCard).height;
      final indicator = find.text('左右滑动 · 1 / 2');
      expect(
        tester.getTopLeft(indicator).dy - tester.getBottomLeft(shortCard).dy,
        inInclusiveRange(7, 12),
      );
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      final longCard = find.widgetWithText(Card, '内容更多的路线');
      expect(tester.getSize(longCard).height, greaterThan(height + 100));
      expect(
        tester.getTopLeft(find.text('左右滑动 · 2 / 2')).dy -
            tester.getBottomLeft(longCard).dy,
        inInclusiveRange(7, 12),
      );
      expect(
        find.descendant(
          of: find.byType(PageView),
          matching: find.byType(SingleChildScrollView),
        ),
        findsNothing,
      );
      await tester.ensureVisible(find.text('单列'));
      await tester.tap(find.text('单列'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('卡片'));
      await tester.tap(find.text('卡片'));
      await tester.pumpAndSettle();
      expect(find.text('左右滑动 · 2 / 2'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('左右滑动 · 2 / 2')).dy -
            tester.getBottomLeft(find.widgetWithText(Card, '内容更多的路线')).dy,
        inInclusiveRange(7, 12),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'moment carousel places its counter immediately after a short card',
    (tester) async {
      final stop = CheckIn(
        id: 'short-moment',
        title: '只有一句话',
        note: '',
        createdAt: DateTime(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                StoryGallery(stops: [stop], initialLayout: StoryLayout.cards),
                const Text('下一个模块'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bottom = tester
          .getBottomLeft(find.byKey(const ValueKey('story-card-short-moment')))
          .dy;
      final counter = tester.getTopLeft(find.text('1 / 1 · 左右滑动，点开看完整图片')).dy;
      expect(counter - bottom, inInclusiveRange(14, 24));
      expect(tester.takeException(), isNull);
    },
  );
}
