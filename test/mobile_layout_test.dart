import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'package:qingliao/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('qingliao/native'),
          (call) async => call.method == 'readHistory'
              ? '[]'
              : call.method == 'readKey'
              ? 'test-key'
              : null,
        );
  });
  testWidgets(
    'thinking control is near composer instead of occupying chat header',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const QingliaoApp());
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.byTooltip('调整思考强度')).dy, greaterThan(600));
    },
  );
  testWidgets('attachment menu offers upload and document creation', (
    tester,
  ) async {
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加文件'));
    await tester.pumpAndSettle();
    expect(find.text('上传附件'), findsOneWidget);
    expect(find.text('创建 PPTX'), findsOneWidget);
    expect(find.textContaining('200 MB'), findsWidgets);
  });
  testWidgets('conversation search filters history titles', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('qingliao/native'),
          (call) async => call.method == 'readHistory'
              ? '[{"id":"a","title":"化学复习","messages":[]},{"id":"b","title":"周报写作","messages":[]}]'
              : null,
        );
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开会话'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索对话'), '周报');
    await tester.pumpAndSettle();
    expect(find.text('周报写作'), findsOneWidget);
    expect(find.text('化学复习'), findsNothing);
  });
  testWidgets('composer remains reachable above keyboard on narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getBottomRight(find.byTooltip('发送消息')).dy,
      lessThanOrEqualTo(512),
    );
    await tester.tap(find.byTooltip('添加文件'));
    await tester.pumpAndSettle();
    expect(find.text('上传附件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('restored activity opens above the reply without hiding it', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('qingliao/native'),
          (call) async => call.method == 'readHistory'
              ? jsonEncode([
                  {
                    'id': 'trace',
                    'title': '执行过程示例',
                    'messages': [
                      {
                        'role': 'assistant',
                        'text': '最终回答',
                        'run': {
                          'elapsedMs': 109400,
                          'toolCount': 1,
                          'status': 'completed',
                          'steps': ['完成网页检索'],
                        },
                      },
                    ],
                  },
                ])
              : null,
        );
    await tester.pumpWidget(const QingliaoApp());
    await tester.pumpAndSettle();
    final trace = find.text('执行过程 · 已完成');
    final reply = find.text('最终回答', findRichText: true);
    expect(tester.getTopLeft(trace).dy, lessThan(tester.getTopLeft(reply).dy));
    expect(find.textContaining('109.4s · 1 次网页检索'), findsOneWidget);
    expect(find.text('完成网页检索'), findsNothing);
    await tester.tap(trace);
    await tester.pumpAndSettle();
    final step = find.text('完成网页检索');
    expect(tester.getTopLeft(step).dy, lessThan(tester.getTopLeft(reply).dy));
    expect(reply.hitTestable(), findsOneWidget);
  });
  testWidgets(
    'long history opens at latest and reader can return after scrolling',
    (tester) async {
      final messages = [
        for (var i = 0; i < 20; i++)
          {
            'role': 'user',
            'text':
                '阅读标记$i\n${List.filled(8, '这是一段用于验证聊天滚动位置的历史消息。').join('\n')}',
            'attachments': [],
          },
      ];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('qingliao/native'),
            (call) async => call.method == 'readHistory'
                ? jsonEncode([
                    {'id': 'long', 'title': '长对话', 'messages': messages},
                  ])
                : null,
          );
      await tester.pumpWidget(const QingliaoApp());
      await tester.pumpAndSettle();
      expect(find.textContaining('阅读标记19'), findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.byTooltip('回到最新消息'), findsOneWidget);
      await tester.tap(find.byTooltip('回到最新消息'));
      await tester.pumpAndSettle();
      expect(find.textContaining('阅读标记19'), findsOneWidget);
    },
  );

  testWidgets(
    'mixed-height history starts at the end of a long last reply and switching chats resets to latest',
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messages = [
        for (var i = 0; i < 40; i++)
          {
            'role': 'user',
            'text': i % 2 == 0
                ? '短消息 $i'
                : List.filled(16, '长消息 $i 这是一段历史内容。').join('\n'),
          },
        {
          'role': 'assistant',
          'text':
              '${List.generate(28, (i) => '段落 $i：${List.filled(5, '用于检查高度变化。').join()}').join('\n\n')}\n\n最终回复标记',
        },
      ];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('qingliao/native'),
            (call) async => call.method == 'readHistory'
                ? jsonEncode([
                    {'id': 'mixed', 'title': '混合历史', 'messages': messages},
                    {
                      'id': 'next',
                      'title': '另一条历史',
                      'messages': [
                        ...messages.take(39),
                        {'role': 'assistant', 'text': '另一个最新标记'},
                      ],
                    },
                  ])
                : null,
          );
      await tester.pumpWidget(const QingliaoApp());
      await tester.pumpAndSettle();
      expect(
        find.text('最终回复标记', findRichText: true).hitTestable(),
        findsOneWidget,
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, 450));
      await tester.pumpAndSettle();
      expect(find.byTooltip('回到最新消息'), findsOneWidget);
      await tester.tap(find.byTooltip('打开会话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('另一条历史'));
      await tester.pumpAndSettle();
      expect(
        find.text('另一个最新标记', findRichText: true).hitTestable(),
        findsOneWidget,
      );
    },
  );
}
