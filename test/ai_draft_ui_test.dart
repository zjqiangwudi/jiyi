import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/models.dart';
import 'package:jiyi_demo/repository.dart';
import 'package:jiyi_demo/services/computer_service.dart';
import 'package:jiyi_demo/screens/ai_story_draft.dart';

class _AiComputer extends ComputerService {
  _AiComputer()
    : super(
        baseUrl: 'http://127.0.0.1:8788',
        token: 'test-token',
        name: 'owner',
      );
  Map? sent;
  @override
  Future<dynamic> request(
    String path, {
    String method = 'GET',
    Object? json,
    List<int>? bytes,
    String contentType = 'application/json',
  }) async {
    if (path == '/ai/config') return {'configured': true};
    expect(path, '/ai/draft');
    sent = json as Map;
    return {'title': '溪边的一天', 'description': '在小桥边听风，慢慢走过树影。'};
  }
}

void main() {
  testWidgets(
    'AI sends only confirmed selected text and returns a draft without saving',
    (tester) async {
      late Directory dir;
      late AppController c;
      final computer = _AiComputer();
      final stop = CheckIn(
        id: 'selected',
        title: '小桥',
        note: '听风',
        photoPath: '/private/photo.jpg',
        createdAt: DateTime(2026),
        location: GeoSample(
          latitude: 30,
          longitude: 120,
          timestamp: DateTime(2026),
        ),
      );
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('ai-ui-');
        final repo = JiyiRepository(directory: dir);
        await repo.initialize();
        c = AppController(repo)..computer = computer;
      });
      addTearDown(() async {
        c.dispose();
        await dir.delete(recursive: true);
      });
      Map<String, String>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  result = await Navigator.of(ctx).push<Map<String, String>>(
                    MaterialPageRoute(
                      builder: (_) => AiStoryDraft(
                        controller: c,
                        stops: [
                          stop,
                          CheckIn(
                            id: 'private',
                            title: '不分享的记录',
                            note: '私密文字',
                            createdAt: DateTime(2026),
                          ),
                        ],
                      ),
                    ),
                  );
                },
                child: const Text('打开 AI'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开 AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pump();
      await tester.ensureVisible(find.text('预览所选文字并生成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('预览所选文字并生成'));
      await tester.pumpAndSettle();
      expect(computer.sent, isNull);
      expect(find.text('将这些文字发送给 DeepSeek？'), findsOneWidget);
      await tester.tap(find.text('确认发送并生成'));
      await tester.pumpAndSettle();
      expect(computer.sent, {
        'confirmed': true,
        'stops': [
          {'title': '小桥', 'note': '听风'},
        ],
      });
      expect(find.text('AI 草稿 · 尚未保存'), findsOneWidget);
      expect(c.hikes.where((r) => !r.isDemo), isEmpty);
      await tester.ensureVisible(find.text('使用草稿，返回编辑页'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('使用草稿，返回编辑页'));
      await tester.pumpAndSettle();
      expect(result!['title'], '溪边的一天');
      expect(c.hikes.where((r) => !r.isDemo), isEmpty);
    },
  );
}
