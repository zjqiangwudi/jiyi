import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/gallery_preferences.dart';
import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/services/discover_entry.dart';
import 'package:jiyi_demo/widgets/route_gallery.dart';
import 'package:jiyi_demo/widgets/story_gallery.dart';
import 'package:jiyi_demo/screens/discovery_discussion.dart';

class _DiscussionComputer extends ComputerService {
  _DiscussionComputer()
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-token',
        name: 'owner',
      );
  Map? sent;
  final snapshot = <String, dynamic>{
    'id': 'discovery-one',
    'title': '溪流旁的路线',
    'author': '朋友',
    'revision': 1,
    'payload': {
      'title': '溪流旁的路线',
      'description': '在桥边停下听溪水。',
      'distanceMeters': 2500,
      'elapsedSeconds': 3600,
      'segments': [
        [
          [120.0, 30.0],
          [120.001, 30.0],
        ],
      ],
      'stories': [
        {'title': '小桥', 'note': '桥边有一处补给点。'},
      ],
    },
  };
  @override
  Future<DiscoverEntry> discussionSnapshot(
    Map<String, dynamic> json,
    Directory cache,
  ) async => DiscoverEntry.fromJson(json, {});
  @override
  Future<List<DiscoverEntry>> discoveries(Directory cache) async => [];
  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    if (path.endsWith('/discussion')) {
      return {
        'revision': 1,
        'history': [],
        'total': sent == null ? 1 : 2,
        'nextBefore': null,
        'discovery': snapshot,
        'comments': [
          {
            'id': 'parent-comment-123456',
            'author': '朋友',
            'body': '这条路有补给吗？',
            'created': 1000000,
            'canDelete': false,
          },
          if (sent != null)
            {
              'id': 'reply-comment-123456',
              'author': 'owner',
              'body': sent!['body'],
              'created': 1000001,
              'canDelete': true,
              'replyTo': {
                'id': sent!['parentId'],
                'author': '朋友',
                'body': '这条路有补给吗？',
              },
            },
        ],
      };
    }
    if (path.endsWith('/comments') && method == 'POST') {
      sent = json as Map;
      return {'id': 'reply-comment-123456'};
    }
    throw StateError('Unexpected request: $path');
  }
}

void main() {
  testWidgets(
    'gallery choices survive scrolling away, reconstruction and reopening preferences',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory dir;
      final preferences = GalleryPreferences();
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('gallery-preferences-');
        await preferences.load(dir.path);
      });
      addTearDown(() async {
        preferences.dispose();
        await dir.delete(recursive: true);
      });
      final stop = CheckIn(
        id: 's',
        title: '小桥',
        note: '风吹过树叶',
        createdAt: DateTime(2026),
      );
      Widget screen() => MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              RouteGallery(
                preferences: preferences,
                preferenceKey: 'mine.routes',
                items: [
                  RouteGalleryItem(
                    route: HikeRecord(
                      id: 'r',
                      title: '山间漫步',
                      startedAt: DateTime(2026),
                    ),
                    stops: [stop],
                    onOpen: () {},
                  ),
                ],
              ),
              const SizedBox(height: 800),
              StoryGallery(
                preferences: preferences,
                preferenceKey: 'mine.moments',
                stops: [stop],
              ),
              const SizedBox(height: 400),
            ],
          ),
        ),
      );
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(RouteGallery),
          matching: find.text('卡片'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(StoryGallery),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(StoryGallery),
          matching: find.text('双列'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 2400));
      await tester.pumpAndSettle();
      final selected = tester.widget<ChoiceChip>(
        find.descendant(
          of: find.byType(RouteGallery),
          matching: find.widgetWithText(ChoiceChip, '卡片'),
        ),
      );
      expect(selected.selected, true);
      expect(preferences.layout('mine.moments', 'single'), 'grid');
      var flushed = false;
      preferences.flush().then((_) => flushed = true);
      while (!flushed) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(
              find.descendant(
                of: find.byType(RouteGallery),
                matching: find.widgetWithText(ChoiceChip, '卡片'),
              ),
            )
            .selected,
        true,
      );
      final reopened = GalleryPreferences();
      await tester.runAsync(() => reopened.load(dir.path));
      expect(reopened.layout('mine.routes', 'single'), 'cards');
      expect(reopened.layout('mine.moments', 'single'), 'grid');
      reopened.dispose();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'route menu shares the bottom-aligned footer row with the story action',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                RouteGallery(
                  items: [
                    RouteGalleryItem(
                      route: HikeRecord(
                        id: 'r',
                        title: '买菜之旅',
                        startedAt: DateTime(2026),
                      ),
                      stops: [],
                      onOpen: () {},
                      menu: PopupMenuButton<String>(
                        tooltip: '路线操作',
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('删除'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = tester.getRect(
        find.widgetWithText(TextButton, '看看完整路线与沿途故事 →'),
      );
      final menu = tester.getRect(find.byTooltip('路线操作'));
      expect(menu.bottom, closeTo(action.bottom, 1));
      expect(menu.left, greaterThan(action.left));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reply keeps selected parent and draft while reading route details and opening keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      late Directory dir;
      late AppController c;
      final computer = _DiscussionComputer();
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('discussion-ui-');
        final repo = JiyiRepository(directory: dir);
        await repo.initialize();
        c = AppController(repo)..computer = computer;
      });
      addTearDown(() async {
        c.dispose();
        await dir.delete(recursive: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: DiscoveryDiscussion(
            controller: c,
            discoveryId: 'discovery-one',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('溪流旁的路线'), findsOneWidget);
      await tester.tap(find.text('回复'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '桥边有补给。');
      await tester.tap(find.text('路线与照片'));
      await tester.pumpAndSettle();
      expect(find.text('在桥边停下听溪水。'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '桥边有补给。',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.tap(find.text('发送回复'));
      await tester.pumpAndSettle();
      expect(computer.sent, {
        'body': '桥边有补给。',
        'parentId': 'parent-comment-123456',
      });
      await tester.tap(find.text('评论与回复'));
      await tester.pumpAndSettle();
      expect(find.text('回复 朋友：这条路有补给吗？'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
