import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qingliao/chat_core.dart';

void main() {
  test('legacy history loads with empty paused queue and no run metadata', () {
    final conversation = Conversation.fromJson({
      'id': 'old',
      'title': '旧对话',
      'messages': [
        {'role': 'user', 'text': '你好'},
      ],
    });
    expect(conversation.pinned, isFalse);
    expect(conversation.queuedMessages, isEmpty);
    expect(conversation.messages.single.run, isNull);
    conversation.pinned = true;
    conversation.queuedMessages.add(ChatMessage.user('later'));
    conversation.messages.add(
      ChatMessage('assistant', 'answer')
        ..run = (RunLog()
          ..addTool('search')
          ..finish()),
    );
    final restored = Conversation.fromJson(
      jsonDecode(jsonEncode(conversation.toJson())),
    );
    expect(restored.pinned, isTrue);
    expect(restored.queuedMessages.single.text, 'later');
    expect(restored.messages.last.run!.toolCount, 1);
    expect(restored.messages.last.run!.status, 'completed');
  });

  testWidgets('run elapsed freezes and finished state cannot be overwritten', (
    tester,
  ) async {
    final run = RunLog(
      startedAt: DateTime.now().subtract(const Duration(seconds: 2)),
    );
    run.stage('连接');
    run.stage('连接');
    expect(run.steps, ['连接']);
    await tester.pump(const Duration(seconds: 2));
    run.addTool('search');
    run.addTool('search');
    expect(run.toolCount, 2);
    expect(run.steps, ['连接', 'search']);
    run.finish(status: 'stopped');
    final elapsed = run.elapsedMs;
    expect(elapsed, greaterThanOrEqualTo(2000));
    await tester.pump(const Duration(seconds: 5));
    run.finish(status: 'failed');
    expect(run.elapsedMs, elapsed);
    expect(run.status, 'stopped');
    final restored = RunLog.fromJson(run.toJson());
    expect(restored.elapsedMs, elapsed);
    expect(restored.status, 'stopped');
  });

  test('persisted logs bound labels and malformed metadata safely', () {
    final run = RunLog.fromJson({
      'startedAt': 'bad',
      'steps': List.generate(100, (i) => '$i'),
      'toolCount': -20,
      'status': 'unknown',
      'elapsedMs': -1,
    });
    expect(run.steps.length, lessThanOrEqualTo(40));
    expect(run.toolCount, 0);
    expect(run.elapsedMs, greaterThanOrEqualTo(0));
    expect(['running', 'completed', 'failed', 'stopped'], contains(run.status));
    for (var i = 0; i < 100; i++) {
      run.stage('$i');
    }
    expect(run.steps.length, lessThanOrEqualTo(40));
  });

  test(
    'current API context excludes queued text and local run metadata',
    () async {
      final conversation = Conversation(
        messages: [ChatMessage.user('current')],
      );
      conversation.messages.single.run = RunLog()..stage('private local stage');
      conversation.queuedMessages.add(ChatMessage.user('queued secret'));
      final api = ChatApi(
        'https://example.com/v1',
        'key',
        'model',
        client: MockClient((request) async {
          expect(request.body, isNot(contains('queued secret')));
          expect(request.body, isNot(contains('private local stage')));
          expect(jsonDecode(request.body)['messages'].last, {
            'role': 'user',
            'content': 'current',
          });
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'ok'},
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(api.close);
      expect(await api.reply(conversation.messages).join(), 'ok');
    },
  );

  for (final status in ['failed', 'stopped']) {
    test('partial $status answer is identified in future model context', () {
      final message = ChatMessage('assistant', 'partial answer')
        ..run = (RunLog()..finish(status: status));
      final content = message.toApi()['content'] as String;
      expect(content, contains('partial answer'));
      expect(content, contains('未完成'));
      expect(content, contains(status == 'failed' ? '失败' : '停止'));
      expect(content, isNot(contains('toolCount')));
    });
  }

  for (final jsonFallback in [false, true]) {
    test(
      'tool count uses completed observed actions with dedup (JSON=$jsonFallback)',
      () async {
        Map<String, dynamic> tool(
          String? id,
          String action, {
          String status = 'completed',
        }) => {
          'type': 'web_search_call',
          'id': ?id,
          'status': status,
          'action': {
            'type': action,
            'query': 'private query',
            'url': 'https://private.example',
          },
        };
        final output = [
          tool('s1', 'search'),
          tool(null, 'open_page'),
          tool('f1', 'find'),
          tool('no', 'search', status: 'in_progress'),
          {
            'type': 'reasoning',
            'summary': [
              {'text': 'private thoughts'},
            ],
          },
          {
            'type': 'message',
            'content': [
              {'type': 'output_text', 'text': 'ok'},
            ],
          },
        ];
        final response = {'status': 'completed', 'output': output};
        String event(Map<String, dynamic> event) =>
            'data: ${jsonEncode(event)}\n\n';
        final wire = jsonFallback
            ? jsonEncode(response)
            : event({
                    'type': 'response.web_search_call.searching',
                    'item_id': 's1',
                  }) +
                  event({
                    'type': 'response.output_item.done',
                    'output_index': 0,
                    'item': output[0],
                  }) +
                  event({
                    'type': 'response.output_item.done',
                    'output_index': 1,
                    'item': output[1],
                  }) +
                  event({
                    'type': 'response.output_item.done',
                    'output_index': 0,
                    'item': output[0],
                  }) +
                  event({'type': 'response.completed', 'response': response});
        final tools = <String>[];
        final api = ChatApi(
          'https://example.com/v1',
          'key',
          'model',
          webSearch: true,
          onTool: tools.add,
          client: MockClient((_) async => http.Response(wire, 200)),
        );
        addTearDown(api.close);
        expect(await api.reply([ChatMessage.user('search')]).join(), 'ok');
        expect(tools, ['search', 'open_page', 'find']);
      },
    );
  }

  test('ID-less tool events fall back to stable output positions', () async {
    final output = [
      {
        'type': 'web_search_call',
        'status': 'completed',
        'action': {'type': 'search'},
      },
      {
        'type': 'web_search_call',
        'status': 'completed',
        'action': {'type': 'find'},
      },
      {
        'type': 'message',
        'content': [
          {'type': 'output_text', 'text': 'ok'},
        ],
      },
    ];
    String event(Map<String, dynamic> event) =>
        'data: ${jsonEncode(event)}\n\n';
    final wire =
        event({'type': 'response.output_item.done', 'item': output[0]}) +
        event({'type': 'response.output_item.done', 'item': output[1]}) +
        event({
          'type': 'response.completed',
          'response': {'status': 'completed', 'output': output},
        });
    final tools = <String>[];
    final api = ChatApi(
      'https://example.com/v1',
      'key',
      'model',
      webSearch: true,
      onTool: tools.add,
      client: MockClient((_) async => http.Response(wire, 200)),
    );
    addTearDown(api.close);
    await api.reply([ChatMessage.user('search')]).drain<void>();
    expect(tools, ['search', 'find']);
  });
}
