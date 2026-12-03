import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingliao/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('qingliao/native'),
          (call) async => call.method == 'readHistory' ? '[]' : '',
        );
  });
  testWidgets('first launch shows composer and configuration', (tester) async {
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    expect(find.text('有什么想一起解决的？'), findsOneWidget);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('API 密钥'), findsOneWidget);
    expect(find.text('保存设置'), findsOneWidget);
  });
  testWidgets('reasoning strength selection persists and restores', (
    tester,
  ) async {
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('调整思考强度'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('极高（xhigh）'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('极高（xhigh）'));
    await tester.pumpAndSettle();
    expect(find.text('思考：极高'), findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).getString('reasoning_effort'),
      'xhigh',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    expect(find.text('思考：极高'), findsOneWidget);
  });
  testWidgets('vault failure still restores existing history', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('qingliao/native'), (
          call,
        ) async {
          if (call.method == 'readKey') throw PlatformException(code: 'vault');
          if (call.method == 'readHistory') {
            return '[{"id":"old","title":"以前的对话","messages":[{"role":"user","text":"保留我的内容","attachments":[]}]}]';
          }
          return null;
        });
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    expect(find.text('保留我的内容'), findsOneWidget);
  });
  testWidgets('small screen stays within layout', (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('添加文件'), findsOneWidget);
  });
  testWidgets('landscape dark mode and large text avoid overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 375);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
