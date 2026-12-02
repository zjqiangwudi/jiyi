import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/widgets/amap_canvas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel('app.jiyi/platform');
  final calls = <MethodCall>[];
  var configured = true;
  Future<Object?> Function()? save;

  setUp(() {
    configured = true;
    calls.clear();
    save = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
          calls.add(call);
          if (call.method == 'amapStatus') {
            return {'configured': configured, 'accepted': false};
          }
          if (call.method == 'setAmapConsent') return save?.call();
          return null;
        });
  });

  Future<void> open(WidgetTester tester, VoidCallback fallback) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AmapCanvas(
            payload: const {'interactive': true},
            onMarkerTap: (_) {},
            onFallback: fallback,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('declining never mounts the SDK or writes consent', (
    tester,
  ) async {
    var fallbacks = 0;
    await open(tester, () => fallbacks++);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(PlatformViewLink), findsNothing);
    await tester.tap(find.text('先用轨迹简图'));
    await tester.pumpAndSettle();
    expect(fallbacks, 1);
    expect(calls.map((c) => c.method), ['amapStatus']);
    expect(find.byType(PlatformViewLink), findsNothing);
  });

  testWidgets('SDK stays unmounted while consent save is pending or fails', (
    tester,
  ) async {
    final pending = Completer<Object?>();
    save = () => pending.future;
    await open(tester, () {});
    await tester.tap(find.text('同意并启用'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'setAmapConsent');
    expect(calls.last.arguments, {'accepted': true});
    expect(find.byType(PlatformViewLink), findsNothing);
    pending.completeError(PlatformException(code: 'SAVE_FAILED'));
    await tester.pumpAndSettle();
    expect(find.text('选择未保存，请重试。'), findsOneWidget);
    expect(find.byType(PlatformViewLink), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing key offers fallback without requesting consent', (
    tester,
  ) async {
    configured = false;
    var fallbacks = 0;
    await open(tester, () => fallbacks++);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PlatformViewLink), findsNothing);
    await tester.tap(find.text('查看轨迹简图'));
    expect(fallbacks, 1);
    expect(calls.map((c) => c.method), ['amapStatus']);
  });
}
