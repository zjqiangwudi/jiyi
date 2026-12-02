import 'support/signed_in.dart';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/app_controller.dart';
import 'package:jiyi_demo/main.dart';
import 'package:jiyi_demo/repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const platform = MethodChannel('app.jiyi/platform');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (call) async {
          if (call.method == 'ensureLocationPermission') return false;
          return null;
        });
  });

  testWidgets(
    'small-screen navigation, full route and private draft survive reload',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory directory;
      late AppController controller;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('jiyi-ui-');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (call) async => directory.path,
            );
        controller = AppController(JiyiRepository(directory: directory));
        await controller.initialize();
        controller.computer = TestComputer();
        final font = File('C:/Windows/Fonts/msyh.ttc');
        if (await font.exists()) {
          final loader = FontLoader('Roboto')
            ..addFont(
              Future.value(ByteData.sublistView(await font.readAsBytes())),
            );
          await loader.load();
        }
        final config = File('.dart_tool/package_config.json');
        final packages =
            (jsonDecode(await config.readAsString()) as Map)['packages']
                as List;
        final flutter =
            packages.firstWhere((p) => p['name'] == 'flutter') as Map;
        final packageRoot = Directory.fromUri(
          config.absolute.uri.resolve(flutter['rootUri'] as String),
        );
        final iconFile = File(
          '${packageRoot.parent.parent.path}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        );
        if (await iconFile.exists()) {
          final icons = FontLoader('MaterialIcons')
            ..addFont(
              Future.value(ByteData.sublistView(await iconFile.readAsBytes())),
            );
          await icons.load();
        }
      });
      final imageKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: imageKey,
          child: JiyiApp(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('迹忆'), findsOneWidget);
      expect(find.text('开始徒步'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await tester.runAsync(() async {
        final boundary =
            imageKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        expect(data, isNotNull);
        expect(data!.lengthInBytes, greaterThan(0));
        if (Platform.environment['JIYI_UPDATE_PREVIEWS'] == '1') {
          final output = File('设计预览/安卓Demo首页.png');
          await output.parent.create(recursive: true);
          await output.writeAsBytes(data.buffer.asUint8List());
        }
        image.dispose();
      });
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('看看完整路线与沿途故事 →'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('看看完整路线与沿途故事 →'));
      await tester.pumpAndSettle();
      expect(find.text('沿途，值得停一停'), findsOneWidget);
      expect(find.text('3.72'), findsOneWidget);
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.text('沿途，值得停一停'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('地图').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('记一刻').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), '今天的风很好');
      await tester.enterText(find.byType(TextField).at(1), '在路上停了一会儿。');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      final save = find.text('存为私人记录 · 待补位置');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(save);
        await controller.repository.flush();
      });
      await tester.pumpAndSettle();
      expect(
        controller.checkIns.where((p) => !p.isDemo).single.title,
        '今天的风很好',
      );
      expect(
        controller.checkIns.where((p) => !p.isDemo).single.location,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        final reloaded = JiyiRepository(directory: directory);
        await reloaded.initialize();
        expect(
          reloaded.checkIns.where((p) => !p.isDemo).single.title,
          '今天的风很好',
        );
        await directory.delete(recursive: true);
      });
    },
  );
}
