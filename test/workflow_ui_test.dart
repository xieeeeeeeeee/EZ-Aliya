import 'dart:convert';
import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingliao/app.dart';

class PendingReply extends http.BaseClient {
  final requests = <Map<String, dynamic>>[];
  final outputs = <StreamController<List<int>>>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(
      jsonDecode((request as http.Request).body) as Map<String, dynamic>,
    );
    final output = StreamController<List<int>>();
    outputs.add(output);
    return http.StreamedResponse(output.stream, 200);
  }

  void complete(int index, [String text = '答复']) {
    outputs[index].add(
      utf8.encode(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': text},
            },
          ],
        })}\n\ndata: [DONE]\n\n',
      ),
    );
    unawaited(outputs[index].close());
  }

  void fail(int index) {
    outputs[index].addError(Exception('测试连接失败'));
    unawaited(outputs[index].close());
  }

  @override
  void close() {} // Deliberately permit late output to exercise stale-run guards.
}

Future<void> flush(WidgetTester tester) async {
  await tester.runAsync(() async {
    await Future<void>.delayed(Duration.zero);
  });
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'restored queue stays paused outside transcript and can be removed',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      String? saved;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('qingliao/native'), (
            call,
          ) async {
            if (call.method == 'readHistory') {
              return jsonEncode([
                {
                  'id': 'a',
                  'title': '待办',
                  'messages': [
                    {'role': 'user', 'text': '先前问题'},
                  ],
                  'queued': [
                    {'role': 'user', 'text': '接下来整理文件'},
                  ],
                },
              ]);
            }
            if (call.method == 'readKey') return 'test-key';
            if (call.method == 'saveHistory') saved = call.arguments as String;
            return null;
          });
      await tester.pumpWidget(const MaterialApp(home: ChatPage()));
      await flush(tester);
      await tester.pumpAndSettle();
      expect(find.text('待发送 · 1'), findsOneWidget);
      expect(find.text('继续队列'), findsOneWidget);
      expect(find.text('接下来整理文件'), findsOneWidget);
      await tester.tap(find.byTooltip('移除待发送消息'));
      await flush(tester);
      await tester.pumpAndSettle();
      expect(find.text('待发送 · 1'), findsNothing);
      expect(saved, isNotNull);
      expect((jsonDecode(saved!) as List).single['queued'], isEmpty);
    },
  );
  Future<PendingReply> start(
    WidgetTester tester, {
    String history = '[]',
    void Function(MethodCall)? observe,
    bool backgroundAllowed = true,
  }) async {
    SharedPreferences.setMockInitialValues({'web_search': false});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('qingliao/native'), (
          call,
        ) async {
          observe?.call(call);
          if (call.method == 'readKey') return 'test-key';
          if (call.method == 'readHistory') return history;
          if (call.method == 'beginBackgroundReply') return backgroundAllowed;
          return null;
        });
    final client = PendingReply();
    await tester.pumpWidget(
      MaterialApp(home: ChatPage(clientFactory: () => client)),
    );
    await flush(tester);
    await tester.pumpAndSettle();
    return client;
  }

  Future<void> draft(WidgetTester tester, String text) async {
    await tester.enterText(find.widgetWithText(TextField, '输入消息…'), text);
    await tester.tap(
      find.byTooltip('发送消息').evaluate().isNotEmpty
          ? find.byTooltip('发送消息')
          : find.byTooltip('加入队列'),
    );
    await flush(tester);
  }

  testWidgets('paused reply is persisted before background protection ends', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final client = await start(tester, observe: calls.add);
    await draft(tester, '后台处理');
    expect(
      calls.where((c) => c.method == 'beginBackgroundReply'),
      hasLength(1),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    client.complete(0, '后台完成的结果');
    await flush(tester);
    final end = calls.lastWhere((c) => c.method == 'endBackgroundReply');
    expect((end.arguments as Map)['status'], 'completed');
    final saved = calls.lastWhere((c) => c.method == 'saveHistory');
    expect(saved.arguments as String, contains('后台完成的结果'));
    expect(calls.indexOf(saved), lessThan(calls.indexOf(end)));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('后台完成的结果'), findsOneWidget);
  });

  testWidgets('background queue handoff keeps protection until final reply', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final client = await start(tester, observe: calls.add);
    await draft(tester, '第一条');
    await draft(tester, '第二条');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    client.complete(0);
    await flush(tester);
    expect(client.requests, hasLength(2));
    expect(calls.where((c) => c.method == 'endBackgroundReply'), isEmpty);
    expect(
      calls.where((c) => c.method == 'beginBackgroundReply'),
      hasLength(2),
    );
    client.complete(1);
    await flush(tester);
    expect(calls.where((c) => c.method == 'endBackgroundReply'), hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  });

  testWidgets('notification stop cancels matching request and pauses queue', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final client = await start(tester, observe: calls.add);
    await draft(tester, '当前处理');
    await draft(tester, '待处理');
    final args =
        calls.singleWhere((c) => c.method == 'beginBackgroundReply').arguments
            as Map;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'qingliao/background',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('interrupted', {'id': args['id'], 'reason': 'stopped'}),
      ),
      (_) {},
    );
    await flush(tester);
    client.complete(0, '过期结果');
    await flush(tester);
    await tester.pumpAndSettle();
    expect(client.requests, hasLength(1));
    expect(find.text('继续队列'), findsOneWidget);
    expect(find.text('过期结果'), findsNothing);
    expect(find.text('执行过程 · 已停止'), findsOneWidget);
  });

  testWidgets('stale notification cannot cancel replacement request', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final client = await start(tester, observe: calls.add);
    await draft(tester, '原请求');
    final oldId =
        (calls.singleWhere((c) => c.method == 'beginBackgroundReply').arguments
            as Map)['id'];
    await draft(tester, '新请求');
    await tester.tap(find.text('立即发送'));
    await flush(tester);
    tester.binding.channelBuffers.push(
      'qingliao/background',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('interrupted', {'id': oldId, 'reason': 'stopped'}),
      ),
      (_) {},
    );
    await flush(tester);
    client.complete(1, '新请求已完成');
    client.complete(0, '旧请求输出');
    await flush(tester);
    await tester.pumpAndSettle();
    expect(find.text('新请求已完成'), findsOneWidget);
    expect(find.text('旧请求输出'), findsNothing);
    final ends = calls.where((c) => c.method == 'endBackgroundReply').toList();
    expect(ends, hasLength(2));
    expect((ends.last.arguments as Map)['status'], 'completed');
    expect((ends.last.arguments as Map)['id'], isNot(oldId));
  });

  testWidgets('background denial keeps foreground chat usable with a warning', (
    tester,
  ) async {
    final client = await start(tester, backgroundAllowed: false);
    await draft(tester, '前台继续');
    expect(client.requests, hasLength(1));
    expect(find.text('系统未允许后台保护，切换应用可能中断回复。'), findsOneWidget);
    client.complete(0, '正常答复');
    await flush(tester);
    await tester.pumpAndSettle();
    expect(find.text('正常答复'), findsOneWidget);
  });

  testWidgets('file content generation also holds background protection', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final client = await start(tester, observe: calls.add);
    await tester.tap(find.byTooltip('创建文件'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '内容要求'), '生成一份背景报告');
    await tester.tap(find.text('生成文件'));
    await flush(tester);
    expect(
      calls.where((c) => c.method == 'beginBackgroundReply'),
      hasLength(1),
    );
    client.complete(
      0,
      jsonEncode({
        'title': '报告',
        'sections': [
          {'heading': '背景', 'body': '正文内容'},
        ],
      }),
    );
    await flush(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('已准备《报告》'), findsOneWidget);
    expect(
      (calls.lastWhere((c) => c.method == 'endBackgroundReply').arguments
          as Map)['status'],
      'completed',
    );
  });

  testWidgets(
    'busy composer queues separately then sends serially after success',
    (tester) async {
      final client = await start(tester);
      await draft(tester, '第一条');
      await draft(tester, '第二条');
      await draft(tester, '第三条');
      expect(client.requests, hasLength(1));
      expect(jsonEncode(client.requests.single), isNot(contains('第二条')));
      expect(find.byTooltip('停止生成'), findsOneWidget);
      expect(find.byTooltip('加入队列'), findsOneWidget);
      client.complete(0);
      await flush(tester);
      expect(client.requests, hasLength(2));
      expect(jsonEncode(client.requests[1]), contains('第二条'));
      expect(jsonEncode(client.requests[1]), isNot(contains('第三条')));
      client.complete(1);
      await flush(tester);
      expect(client.requests, hasLength(3));
      client.complete(2);
      await flush(tester);
      await tester.pumpAndSettle();
      expect(find.text('执行过程 · 已完成'), findsWidgets);
      expect(find.text('待发送 · 1'), findsNothing);
      expect(client.requests, hasLength(3));
    },
  );
  testWidgets(
    'stop pauses pending messages and continue preserves unsent draft',
    (tester) async {
      final client = await start(tester);
      await draft(tester, '第一条');
      await draft(tester, '第二条');
      await tester.enterText(
        find.widgetWithText(TextField, '输入消息…'),
        '尚未排队的草稿',
      );
      await tester.tap(find.byTooltip('停止生成'));
      await flush(tester);
      client.complete(0, '停止后的过期内容');
      await flush(tester);
      await tester.pumpAndSettle();
      expect(client.requests, hasLength(1));
      expect(find.text('继续队列'), findsOneWidget);
      expect(find.text('执行过程 · 已停止'), findsOneWidget);
      expect(find.text('停止后的过期内容'), findsNothing);
      await tester.tap(find.text('继续队列'));
      await flush(tester);
      expect(client.requests, hasLength(2));
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, '输入消息…'))
            .controller!
            .text,
        '尚未排队的草稿',
      );
      client.complete(1);
      await flush(tester);
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'immediate send cancels active run and dispatches chosen item only once',
    (tester) async {
      final client = await start(tester);
      await draft(tester, '正在处理');
      await draft(tester, '改为处理这条');
      await tester.tap(find.text('立即发送'));
      await flush(tester);
      expect(client.requests, hasLength(2));
      client.complete(0, '过期输出');
      await flush(tester);
      expect(client.requests, hasLength(2));
      expect(find.text('过期输出'), findsNothing);
      client.complete(1, '最新输出');
      await flush(tester);
      await tester.pumpAndSettle();
      expect(client.requests, hasLength(2));
      expect(find.text('执行过程 · 已停止'), findsOneWidget);
      expect(find.text('执行过程 · 已完成'), findsOneWidget);
    },
  );
  testWidgets('failure pauses queue with truthful failed run', (tester) async {
    final client = await start(tester);
    await draft(tester, '第一条');
    await draft(tester, '稍后处理');
    client.fail(0);
    await flush(tester);
    await tester.pumpAndSettle();
    expect(client.requests, hasLength(1));
    expect(find.text('继续队列'), findsOneWidget);
    expect(find.text('执行过程 · 未完成'), findsOneWidget);
  });
  testWidgets(
    'queued indexed attachments are retained and never resolved at restart',
    (tester) async {
      final retained = <String>[];
      var resolved = false;
      final client = await start(
        tester,
        history: jsonEncode([
          {
            'id': 'a',
            'title': '资料',
            'messages': [],
            'queued': [
              {
                'role': 'user',
                'text': '阅读资料',
                'attachments': [
                  {'name': '资料.pdf', 'documentId': 'queued-id'},
                ],
              },
            ],
          },
        ]),
        observe: (call) {
          if (call.method == 'pruneIndexes') {
            retained.addAll((call.arguments as List).cast<String>());
          }
          if (call.method == 'resolveDocument') resolved = true;
        },
      );
      expect(retained, contains('queued-id'));
      expect(resolved, isFalse);
      expect(client.requests, isEmpty);
    },
  );
  testWidgets('queue and composer fit landscape dark mode with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(740, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await start(
      tester,
      history: jsonEncode([
        {
          'id': 'a',
          'title': '队列',
          'messages': [],
          'queued': List.generate(
            10,
            (i) => {'role': 'user', 'text': '待发送的长消息 $i'},
          ),
        },
      ]),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const ChatPage(),
      ),
    );
    await flush(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('发送消息'), findsOneWidget);
  });
  testWidgets('queue limit preserves the eleventh draft', (tester) async {
    final client = await start(tester);
    await draft(tester, '当前问题');
    for (var i = 0; i < 10; i++) {
      await draft(tester, '队列 $i');
    }
    await draft(tester, '保留草稿');
    expect(find.text('待发送 · 10'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, '输入消息…'))
          .controller!
          .text,
      '保留草稿',
    );
    expect(client.requests, hasLength(1));
    await tester.tap(find.byTooltip('停止生成'));
    client.complete(0);
    await flush(tester);
    await tester.pumpAndSettle();
  });
  testWidgets(
    'pin sorting rename and export actions persist and use native bridge',
    (tester) async {
      String? saved;
      final exports = <MethodCall>[];
      await start(
        tester,
        history: jsonEncode([
          {'id': 'a', 'title': '普通对话', 'messages': []},
          {'id': 'b', 'title': '置顶对话示例', 'pinned': true, 'messages': []},
        ]),
        observe: (call) {
          if (call.method == 'saveHistory') saved = call.arguments as String;
          if (call.method == 'exportConversation') exports.add(call);
        },
      );
      await tester.tap(find.byTooltip('打开会话'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('置顶对话示例')).dy,
        lessThan(tester.getTopLeft(find.text('普通对话')).dy),
      );
      await tester.tap(find.byTooltip('会话操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消置顶'));
      await tester.pumpAndSettle();
      expect((jsonDecode(saved!) as List)[1]['pinned'], isFalse);
      await tester.tap(find.byTooltip('会话操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '对话名称'), '新的名称');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('新的名称'), findsOneWidget);
      await tester.tap(find.byTooltip('会话操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('导出 Markdown'));
      await tester.pumpAndSettle();
      expect(exports, hasLength(1));
      await tester.tap(find.byTooltip('会话操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('分享对话'));
      await tester.pumpAndSettle();
      expect(exports, hasLength(2));
      expect((exports.last.arguments as Map)['share'], isTrue);
    },
  );
  testWidgets('queue composer stays scrollable above landscape keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(740, 360);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 150);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await start(
      tester,
      history: jsonEncode([
        {
          'id': 'a',
          'title': '队列',
          'messages': [],
          'queued': [
            {'role': 'user', 'text': '待发送'},
          ],
        },
      ]),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getBottomRight(find.byTooltip('发送消息')).dy,
      lessThanOrEqualTo(210),
    );
  });
}
