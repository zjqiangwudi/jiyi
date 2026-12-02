import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiyi_demo/screens/map_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'saved Key stays masked; editing is explicit and clears plaintext after save',
    (tester) async {
      final calls = <MethodCall>[];
      var masked = 'aaa***aaa';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('app.jiyi/platform'), (
            call,
          ) async {
            calls.add(call);
            if (call.method == 'saveAmapKey') {
              masked = 'bbb***bbb';
              return null;
            }
            return {
              'configured': true,
              'maskedKey': masked,
              'packageName': 'app.example',
              'sha1': 'TEST',
            };
          });
      await tester.pumpWidget(const MaterialApp(home: MapSettings()));
      await tester.pumpAndSettle();
      expect(find.text('已保存 · aaa***aaa'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('修改'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await tester.enterText(find.byType(TextField), 'b' * 32);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'saveAmapKey').single.arguments, {
        'key': 'b' * 32,
      });
      expect(find.byType(TextField), findsNothing);
      expect(find.text('已保存 · bbb***bbb'), findsOneWidget);
      expect(find.text('b' * 32), findsNothing);
    },
  );
}
